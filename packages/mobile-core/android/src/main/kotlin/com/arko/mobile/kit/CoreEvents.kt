package com.arko.mobile.kit

import com.arko.mobile.CoreEvent
import com.arko.mobile.EventStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow

fun EventStream.asFlow(): Flow<CoreEvent> = flow {
    try {
        while (true) {
            emit(next() ?: break)
        }
    } catch (cancelled: CancellationException) {
        stop()
        throw cancelled
    }
}
