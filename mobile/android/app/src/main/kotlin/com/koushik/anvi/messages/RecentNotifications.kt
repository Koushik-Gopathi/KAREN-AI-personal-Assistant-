package com.koushik.anvi.messages

/** A notification as "read my notifications" uses it: no icons or pictures. */
data class SeenNotification(
    val packageName: String,
    val title: String?,
    val content: String?,
    val onGoing: Boolean,
    val postTime: Long,
) {
    fun toMap(): Map<String, Any?> =
        mapOf("packageName" to packageName, "title" to title, "content" to content, "onGoing" to onGoing, "postTime" to postTime)
}

/**
 * The words of the last [MAX] notifications, in the `:messages` process's memory only (never saved), so "read my
 * notifications" also finds ones already cleared from the shade. Android only lists the ones still showing.
 */
class RecentNotifications {
    companion object {
        const val MAX = 60
        const val MAX_TEXT = 2000
        private const val KAREN = "com.koushik.anvi"
    }

    private val kept = ArrayDeque<SeenNotification>()

    @Synchronized
    fun add(n: SeenNotification) {
        if (n.content.isNullOrEmpty() || n.onGoing || n.packageName == KAREN) return
        kept.addLast(n.copy(content = n.content.take(MAX_TEXT), title = n.title?.take(MAX_TEXT)))
        while (kept.size > MAX) kept.removeFirst()
    }

    /** Newest first, in the shape of `activeNotifications`. */
    @Synchronized
    fun list(): List<Map<String, Any?>> = kept.asReversed().map { it.toMap() }
}
