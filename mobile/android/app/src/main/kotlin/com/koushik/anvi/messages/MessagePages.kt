package com.koushik.anvi.messages

/**
 * Kept messages cross from the `:messages` process in pages: what crosses between processes must stay well
 * under Android's 1 MB, and a week of Chosen chats could be more.
 */
object MessagePages {
    /** Characters of [Wire] text per answer: under 1 MB even at two bytes a character, with room to spare. */
    const val BUDGET = 200_000
    private const val ENVELOPE = 64 // {"messages":[...],"more":false}

    /** The oldest of [rows] that fit in [budget], and whether more are left: `{messages, more}`. */
    fun page(rows: List<Map<String, Any?>>, budget: Int = BUDGET): Map<String, Any?> {
        val out = mutableListOf<Map<String, Any?>>()
        var used = ENVELOPE
        for (row in rows) {
            var fitted = row
            var size = Wire.encode(row).length + 1
            while (size > budget - ENVELOPE) { // one message longer than a page: its words are cut to fit
                val text = fitted["text"]?.toString().orEmpty()
                if (text.isEmpty()) break
                fitted = fitted + ("text" to text.take((text.length - (size - (budget - ENVELOPE)) - 16).coerceAtLeast(0)))
                size = Wire.encode(fitted).length + 1
            }
            if (out.isNotEmpty() && used + size > budget) return mapOf("messages" to out, "more" to true)
            out.add(fitted)
            used += size
        }
        return mapOf("messages" to out, "more" to false)
    }

    /** Every message after [afterId], asking [fetch] (one answer of [page]) as often as needed, oldest first. */
    fun all(afterId: Long, fetch: (Long) -> Map<*, *>): List<Any?> {
        val out = mutableListOf<Any?>()
        var after = afterId
        while (true) {
            val answer = fetch(after)
            val rows = answer["messages"] as? List<*> ?: return out
            out.addAll(rows)
            val last = (rows.lastOrNull() as? Map<*, *>)?.get("id") as? Number
            if (answer["more"] != true || last == null || last.toLong() <= after) return out
            after = last.toLong()
        }
    }
}
