package com.arko.phone

import android.content.Context
import com.arko.search.ClipboardOffer
import com.arko.search.ClipboardOffers

object ClipboardPayloads {
    fun offer(context: Context): String? = when (ClipboardOffers.peek(context)) {
        ClipboardOffer.Link -> "link"
        ClipboardOffer.Text -> "text"
        null -> null
    }
}
