package com.koushik.anvi.messages

/**
 * How requests and answers cross between Karen's app and the `:messages` process: as JSON text in a Bundle.
 * Only what the `karen/messages` and `karen/share` channels carry is supported: maps with string keys, lists,
 * strings, whole numbers (always read back as Long), other numbers (Double), booleans and null.
 * Plain Kotlin, so it is tested on the JVM; Android's own org.json isn't there in those tests.
 */
object Wire {
    fun request(method: String, args: Any?): String = encode(mapOf("method" to method, "args" to args))

    /** The method and its arguments; fails on text that isn't a request. */
    fun readRequest(text: String): Pair<String, Any?> {
        val m = decode(text) as? Map<*, *> ?: throw IllegalArgumentException("not a request")
        val method = m["method"] as? String ?: throw IllegalArgumentException("no method")
        return method to m["args"]
    }

    fun encode(value: Any?): String = StringBuilder().also { write(it, value) }.toString()

    private fun write(out: StringBuilder, value: Any?) {
        when (value) {
            null -> out.append("null")
            is String -> writeString(out, value)
            is Boolean -> out.append(value)
            is Int, is Long, is Short, is Byte -> out.append(value)
            is Number -> {
                val d = value.toDouble()
                require(!d.isNaN() && !d.isInfinite()) { "not a JSON number" }
                out.append(d)
            }
            is Map<*, *> -> {
                out.append('{')
                var first = true
                for ((k, v) in value) {
                    if (!first) out.append(',')
                    first = false
                    writeString(out, k.toString())
                    out.append(':')
                    write(out, v)
                }
                out.append('}')
            }
            is Iterable<*> -> {
                out.append('[')
                var first = true
                for (v in value) {
                    if (!first) out.append(',')
                    first = false
                    write(out, v)
                }
                out.append(']')
            }
            is Array<*> -> write(out, value.asList())
            else -> writeString(out, value.toString())
        }
    }

    private fun writeString(out: StringBuilder, s: String) {
        out.append('"')
        for (c in s) {
            when (c) {
                '"' -> out.append("\\\"")
                '\\' -> out.append("\\\\")
                '\n' -> out.append("\\n")
                '\r' -> out.append("\\r")
                '\t' -> out.append("\\t")
                else -> if (c < ' ') out.append("\\u").append(String.format("%04x", c.code)) else out.append(c)
            }
        }
        out.append('"')
    }

    fun decode(text: String): Any? {
        val reader = Reader(text)
        val value = reader.value()
        reader.end()
        return value
    }

    private class Reader(private val s: String) {
        private var i = 0

        fun end() {
            space()
            if (i != s.length) fail("extra text")
        }

        fun value(): Any? {
            space()
            if (i >= s.length) fail("nothing to read")
            return when (val c = s[i]) {
                '{' -> obj()
                '[' -> list()
                '"' -> string()
                't' -> word("true", true)
                'f' -> word("false", false)
                'n' -> word("null", null)
                else -> if (c == '-' || c in '0'..'9') number() else fail("unexpected '$c'")
            }
        }

        private fun obj(): Map<String, Any?> {
            val map = LinkedHashMap<String, Any?>()
            i++ // {
            space()
            if (peek() == '}') {
                i++
                return map
            }
            while (true) {
                space()
                if (peek() != '"') fail("expected a key")
                val key = string()
                space()
                expect(':')
                map[key] = value()
                space()
                when (next()) {
                    ',' -> continue
                    '}' -> return map
                    else -> fail("expected , or }")
                }
            }
        }

        private fun list(): List<Any?> {
            val list = ArrayList<Any?>()
            i++ // [
            space()
            if (peek() == ']') {
                i++
                return list
            }
            while (true) {
                list.add(value())
                space()
                when (next()) {
                    ',' -> continue
                    ']' -> return list
                    else -> fail("expected , or ]")
                }
            }
        }

        private fun string(): String {
            i++ // "
            val out = StringBuilder()
            while (true) {
                val c = next()
                when (c) {
                    '"' -> return out.toString()
                    '\\' -> when (val e = next()) {
                        '"', '\\', '/' -> out.append(e)
                        'n' -> out.append('\n')
                        'r' -> out.append('\r')
                        't' -> out.append('\t')
                        'b' -> out.append('\b')
                        'f' -> out.append('\u000c')
                        'u' -> {
                            if (i + 4 > s.length) fail("short \\u")
                            out.append(s.substring(i, i + 4).toInt(16).toChar())
                            i += 4
                        }
                        else -> fail("bad escape")
                    }
                    else -> out.append(c)
                }
            }
        }

        private fun number(): Number {
            val start = i
            if (peek() == '-') i++
            while (i < s.length && (s[i].isDigit() || s[i] in ".eE+-")) i++
            val text = s.substring(start, i)
            val whole = text.none { it in ".eE" }
            return (if (whole) text.toLongOrNull() else text.toDoubleOrNull()) ?: fail("bad number")
        }

        private fun word(word: String, value: Any?): Any? {
            if (!s.startsWith(word, i)) fail("unexpected text")
            i += word.length
            return value
        }

        private fun space() {
            while (i < s.length && s[i].isWhitespace()) i++
        }

        private fun peek(): Char = if (i < s.length) s[i] else fail("text ends early")

        private fun next(): Char = peek().also { i++ }

        private fun expect(c: Char) {
            if (next() != c) fail("expected $c")
        }

        private fun fail(why: String): Nothing = throw IllegalArgumentException("$why at $i")
    }
}
