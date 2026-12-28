package com.arko.android.browse

import android.content.Context
import com.arko.android.core.CoreStore
import com.arko.android.telemetry.Counted
import com.arko.android.telemetry.NativeTelemetry
import com.arko.browser.DownloadOutcome
import com.arko.browser.DownloadProgress
import com.arko.browser.DownloadStart
import com.arko.browser.PageDownload
import com.arko.browser.PageEngine
import com.arko.browser.SystemDownloads
import com.arko.mobile.DownloadRecord
import com.arko.mobile.DownloadState
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

class DownloadCenter internal constructor(
    scope: CoroutineScope,
    private val system: SystemDownloads,
    private val remove: suspend (String) -> Unit = {},
    private val save: suspend (DownloadRecord) -> Unit,
) {
    constructor(context: Context, store: CoreStore, engine: () -> PageEngine?, scope: CoroutineScope) :
        this(scope, SystemDownloads(context, engine), { store.downloads.remove(listOf(it)) }, { store.downloads.put(it) })

    private val writes = Channel<suspend () -> Unit>(Channel.UNLIMITED)
    private val records = ConcurrentHashMap<Long, DownloadRecord>()
    private val replacing = ConcurrentHashMap<String, String>()
    private val countWindows = ConcurrentHashMap<Long, Long>()
    private val finishedFlow = MutableSharedFlow<String>(extraBufferCapacity = 4)
    val finished = finishedFlow.asSharedFlow()

    val active: StateFlow<List<DownloadProgress>> = system.active

    internal val prompts = PendingDownloads()
    val pending: StateFlow<PageDownload?> = prompts.head

    fun ask(download: PageDownload): Boolean = prompts.offer(download)

    fun confirm(download: PageDownload): Boolean = prompts.takeIfHead(download)?.let(::start) ?: false

    fun decline(download: PageDownload): Boolean = prompts.decline(download)

    init {
        scope.launch {
            for (write in writes) runCatching { write() }
        }
        scope.launch {
            system.cancellations.collect { cancelled ->
                val record = records.remove(cancelled.id) ?: return@collect
                if (!cancelled.isPrivate) put(record.copy(state = DownloadState.CANCELLED, finishedMs = System.currentTimeMillis()))
                NativeTelemetry.countIn(Counted.DownloadsCancelled, countWindows.remove(cancelled.id))
            }
        }
        scope.launch {
            system.identifiedOutcomes.collect { identified ->
                val record = records.remove(identified.id) ?: return@collect
                val outcome = identified.outcome
                val done = when (outcome) {
                    is DownloadOutcome.Finished -> record.copy(fileName = outcome.fileName, state = DownloadState.FINISHED, finishedMs = System.currentTimeMillis(), receivedBytes = outcome.bytes ?: maxOf(record.receivedBytes, record.expectedBytes ?: 0L), expectedBytes = outcome.bytes ?: record.expectedBytes)
                    is DownloadOutcome.Failed -> record.copy(state = DownloadState.FAILED, failure = outcome.reason.name, finishedMs = System.currentTimeMillis())
                }
                if (!outcome.isPrivate) put(done)
                val opened = countWindows.remove(identified.id)
                if (!outcome.isPrivate) NativeTelemetry.countIn(if (outcome is DownloadOutcome.Finished) Counted.DownloadsSaved else Counted.DownloadsFailed, opened)
                if (outcome is DownloadOutcome.Finished) finishedFlow.tryEmit(outcome.fileName)
            }
        }
        scope.launch {
            system.active.collect { list ->
                list.forEach { progress ->
                    val record = records[progress.id] ?: return@forEach
                    records[progress.id] = record.copy(receivedBytes = progress.bytes, expectedBytes = progress.total ?: record.expectedBytes)
                }
            }
        }
    }

    fun start(download: PageDownload): Boolean {
        val started = system.start(download)
        if (started !is DownloadStart.Started) return false
        val record = DownloadRecord(
            id = UUID.randomUUID().toString(),
            sourceUrl = download.url,
            fileName = download.fileName,
            mimeType = download.mimeType,
            expectedBytes = download.contentLength.takeIf { it > 0 },
            receivedBytes = 0L,
            state = DownloadState.RUNNING,
            failure = null,
            startedMs = System.currentTimeMillis(),
            finishedMs = null,
        )
        records[started.id] = record
        if (!download.isPrivate) NativeTelemetry.window()?.let { countWindows[started.id] = it }
        download.retryOf?.let { replacing[record.id] = it }
        if (!download.isPrivate) put(record)
        return true
    }

    fun cancel(id: Long) = system.cancel(id)

    internal fun isTracking(id: Long): Boolean = records.containsKey(id)

    private fun put(record: DownloadRecord) {
        writes.trySend {
            save(record)
            replacing[record.id]?.let { remove(it) }
            replacing.remove(record.id)
        }
    }
}

class PendingDownloads(private val most: Int = MOST_WAITING) {
    private val waiting = ArrayDeque<PageDownload>()
    private val headState = MutableStateFlow<PageDownload?>(null)
    val head: StateFlow<PageDownload?> = headState.asStateFlow()

    val size: Int @Synchronized get() = waiting.size

    fun offer(download: PageDownload): Boolean {
        val accepted = synchronized(this) {
            val fits = waiting.size < most && waiting.none { it.url == download.url && it.isPrivate == download.isPrivate }
            if (fits) {
                waiting.addLast(download)
                headState.value = waiting.first()
            }
            fits
        }
        if (!accepted) download.source?.release()
        return accepted
    }

    @Synchronized
    fun take(): PageDownload? {
        val first = waiting.removeFirstOrNull()
        headState.value = waiting.firstOrNull()
        return first
    }

    @Synchronized
    fun takeIfHead(download: PageDownload): PageDownload? {
        if (waiting.firstOrNull() !== download) return null
        return take()
    }

    fun decline(download: PageDownload): Boolean {
        val declined = takeIfHead(download) ?: return false
        declined.source?.release()
        return true
    }

    fun dropWhere(drop: (PageDownload) -> Boolean) {
        val dropped = synchronized(this) {
            val (gone, staying) = waiting.partition(drop)
            waiting.clear()
            waiting.addAll(staying)
            headState.value = waiting.firstOrNull()
            gone
        }
        dropped.forEach { it.source?.release() }
    }

    companion object {
        const val MOST_WAITING = 8
    }
}
