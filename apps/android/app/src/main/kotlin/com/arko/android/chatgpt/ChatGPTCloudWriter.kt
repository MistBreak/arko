package com.arko.android.chatgpt

import com.arko.android.reading.CloudFailure
import com.arko.android.reading.CloudWriter
import com.arko.chatgpt.ChatGPTFailure
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn

class ChatGPTCloudWriter(private val account: ChatGPTAccount, scope: CoroutineScope) : CloudWriter {
    override val isConnected: StateFlow<Boolean> = account.state.map { it.isConnected }.stateIn(scope, SharingStarted.Eagerly, account.isConnected)

    override suspend fun stream(instructions: String, prompt: String, onText: (String) -> Unit): String = try {
        account.streamAnswer(instructions, prompt, onText).displayName
    } catch (failure: ChatGPTFailure) {
        throw CloudFailure(failure.message)
    }
}
