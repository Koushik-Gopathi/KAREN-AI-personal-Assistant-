package com.koushik.anvi.messages

import android.app.Notification
import android.os.Build
import android.os.Bundle
import android.service.notification.StatusBarNotification
import androidx.core.app.NotificationCompat

/** Turns an Android notification into a [PostedNotification]: the only place that knows Android's shapes. */
object NotificationReader {
    private const val MAX_TEXT = 4000
    private val NOT_A_NAME = setOf("you", "me")

    fun read(sbn: StatusBarNotification, replyKey: String?): PostedNotification {
        val n = sbn.notification
        val extras = n.extras ?: Bundle()
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()
        val style = try {
            NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(n)
        } catch (e: Exception) {
            null
        }
        val base = PostedNotification(
            pkg = sbn.packageName,
            chat = title,
            isGroup = false,
            messages = emptyList(),
            isGroupSummary = n.flags and Notification.FLAG_GROUP_SUMMARY != 0,
            isOngoing = n.flags and Notification.FLAG_ONGOING_EVENT != 0,
            replyKey = replyKey,
            isConversation = false,
        )
        if (style != null && style.messages.isNotEmpty()) {
            val user = style.user.name?.toString()?.trim()
            return base.copy(
                // a 1:1 chat often has no conversation title: the notification's title is the person
                chat = style.conversationTitle?.toString() ?: title,
                isGroup = style.isGroupConversation,
                isConversation = true,
                messages = style.messages.map { m ->
                    PostedMessage(
                        sender = m.person?.name?.toString(),
                        text = m.text?.toString().orEmpty().take(MAX_TEXT),
                        postedAt = if (m.timestamp > 0) m.timestamp else sbn.postTime,
                    )
                },
                userNames = listOfNotNull(user).filter { it.isNotEmpty() && it.lowercase() !in NOT_A_NAME },
            )
        }
        // No MessagingStyle (email apps, or an older WhatsApp layout): one message from the title.
        val text = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT) ?: extras.getCharSequence(Notification.EXTRA_TEXT))
            ?.toString().orEmpty().take(MAX_TEXT)
        return base.copy(
            messages = listOf(PostedMessage(title, text, sbn.postTime, senderAddress = mailAddress(extras))),
        )
    }

    /** The sender's address, when the app lists the people on the notification as mailto: links. */
    @Suppress("DEPRECATION")
    private fun mailAddress(extras: Bundle): String? {
        val uris = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= 28) {
            extras.getParcelableArrayList<android.app.Person>(Notification.EXTRA_PEOPLE_LIST)
                ?.mapNotNullTo(uris) { it.uri }
        }
        extras.getStringArray(Notification.EXTRA_PEOPLE)?.let { uris.addAll(it) }
        return uris.firstOrNull { it.startsWith("mailto:", ignoreCase = true) }?.substringAfter(':')
    }
}
