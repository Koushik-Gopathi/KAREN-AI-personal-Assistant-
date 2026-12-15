package com.koushik.anvi.messages

import java.security.MessageDigest

/** One message inside a posted notification, already read out of Android's notification objects. */
data class PostedMessage(
    /** Who wrote it; null when the phone's user wrote it. */
    val sender: String?,
    val text: String,
    val postedAt: Long,
    /** The sender's email address, when the app shows one. */
    val senderAddress: String? = null,
)

/** A notification as the listener saw it, with no Android types, so the rules below run on a plain JVM. */
data class PostedNotification(
    val pkg: String,
    /** The chat's name: the group or person for WhatsApp, the sender for email. */
    val chat: String?,
    val isGroup: Boolean,
    val messages: List<PostedMessage>,
    val isGroupSummary: Boolean = false,
    val isOngoing: Boolean = false,
    /** Names the phone's user goes by, for noticing mentions. */
    val userNames: List<String> = emptyList(),
    /** Identifies the notification's reply action while the notification exists. */
    val replyKey: String? = null,
)

/** A message Karen keeps, in the shape of the `karen/messages` channel (minus the store's id). */
data class KeptMessage(
    /** Same for the same message however many times the chat's notification is reposted. */
    val key: String,
    val app: String,
    val chat: String,
    val sender: String,
    val senderAddress: String?,
    val text: String,
    val postedAt: Long,
    val isGroup: Boolean,
    val mentionsUser: Boolean,
    val replyKey: String?,
)

/** What one notification gave: the messages to keep, and the chat's name to remember (names only). */
data class Capture(val kept: List<KeptMessage>, val chatSeen: String?)

/**
 * Decides which messages from a posted notification Karen may keep: only from Chosen chats (or chosen
 * email senders), never one-time codes, bank alerts or passwords, and nothing older than seven days.
 */
class MessageFilter(private val clock: () -> Long) {

    fun capture(notification: PostedNotification, chosen: List<String>): Capture {
        val app = APPS[notification.pkg]
        val chat = notification.chat?.trim().orEmpty()
        if (app == null || chat.isEmpty() || notification.isGroupSummary || notification.isOngoing) {
            return Capture(emptyList(), null)
        }
        val isEmail = app != WHATSAPP
        val cutoff = retentionCutoff()
        val kept = LinkedHashMap<String, KeptMessage>()
        for (m in notification.messages) {
            val sender = m.sender?.trim()
            if (sender.isNullOrEmpty() || m.text.isBlank() || m.postedAt < cutoff) continue
            if (!isChosen(chat, m.senderAddress, chosen)) continue
            if (SensitiveText.matches(m.text)) continue
            val key = keyOf(app, chat, sender, m.postedAt, m.text)
            kept.getOrPut(key) {
                KeptMessage(
                    key = key,
                    app = app,
                    chat = chat,
                    sender = sender,
                    senderAddress = m.senderAddress,
                    text = m.text,
                    postedAt = m.postedAt,
                    isGroup = !isEmail && notification.isGroup,
                    mentionsUser = !isEmail && mentions(m.text, notification.userNames),
                    replyKey = if (isEmail) null else notification.replyKey,
                )
            }
        }
        return Capture(kept.values.toList(), chat)
    }

    /** Whether a chat (or email sender) is covered by the chosen list. */
    fun isChosen(chat: String, senderAddress: String?, chosen: List<String>): Boolean =
        chosen.any { ChatName.matches(it, chat, senderAddress) }

    /** Saved messages posted before this are deleted. */
    fun retentionCutoff(): Long = clock() - RETENTION_MS

    private fun mentions(text: String, userNames: List<String>): Boolean {
        val words = ChatName.words(text)
        return userNames.flatMap { ChatName.words(it) }.filter { it.length >= 3 }.any { it in words }
    }

    private fun keyOf(app: String, chat: String, sender: String, postedAt: Long, text: String): String {
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(listOf(app, chat, sender, postedAt.toString(), text).joinToString("\u0000").toByteArray())
        return digest.joinToString("") { "%02x".format(it) }
    }

    companion object {
        const val RETENTION_MS = 7L * 24 * 60 * 60 * 1000
        private const val WHATSAPP = "whatsapp"

        /** The apps Karen reads messages from, by package, with the name the channel uses. */
        val APPS = mapOf(
            "com.whatsapp" to WHATSAPP,
            "com.whatsapp.w4b" to WHATSAPP,
            "com.google.android.gm" to "gmail",
            "com.microsoft.office.outlook" to "outlook",
        )
    }
}

/** Matching a name the user said against a real chat name or email sender. */
internal object ChatName {
    private val DOMAIN = Regex("^@?[a-z0-9-]+(\\.[a-z0-9-]+)+$")
    private val ADDRESS = Regex("[a-z0-9._%+-]+@([a-z0-9-]+(\\.[a-z0-9-]+)+)")

    /** Lowercase words, split on anything that isn't a letter or digit. */
    fun words(s: String): List<String> = s.lowercase().split(Regex("[^\\p{L}\\p{N}]+")).filter { it.isNotEmpty() }

    fun matches(chosen: String, chat: String, senderAddress: String?): Boolean {
        val entry = chosen.trim().lowercase()
        if (entry.isEmpty()) return false
        val addresses = (listOfNotNull(senderAddress) + chat).flatMap { a ->
            ADDRESS.findAll(a.lowercase()).map { it.value }.toList()
        }
        if (ADDRESS.matches(entry)) return entry in addresses
        if (DOMAIN.matches(entry)) {
            val domain = entry.removePrefix("@")
            return addresses.any { a -> a.substringAfter('@').let { it == domain || it.endsWith(".$domain") } }
        }
        return wordsMatch(words(entry), words(chat))
    }

    /** True when the chosen words, run together, equal a run of whole words in the chat's name. */
    private fun wordsMatch(chosen: List<String>, chat: List<String>): Boolean {
        val target = chosen.joinToString("")
        if (target.isEmpty()) return false
        for (start in chat.indices) {
            val run = StringBuilder()
            for (end in start until chat.size) {
                run.append(chat[end])
                if (run.length > target.length) break
                if (run.toString() == target) return true
            }
        }
        return false
    }
}

/** One-time codes, bank and UPI alerts, and anything that looks like a password or key. */
internal object SensitiveText {
    private val PATTERNS = listOf(
        // one-time codes
        Regex("\\b(otp|one[ -]?time (pass(word|code)?|code|pin)|verification code|security code|login code|auth(entication)? code|2fa|passcode)\\b"),
        Regex("\\bcode\\b\\D{0,20}\\b\\d{4,8}\\b"),
        Regex("\\b\\d{4,8}\\b\\D{0,30}\\bcode\\b"),
        // bank and UPI
        // (a fee reminder that says "pay by net banking" is a Deadline, so banking words alone don't count)
        Regex("\\b(upi|a/c|acct|ifsc|neft|imps|rtgs|avl\\.? bal|available balance|card ending|cvv)\\b"),
        Regex("\\b(debited|credited)\\b"),
        Regex("(\\brs\\.?|\\binr\\b|₹)\\s?\\d[\\d,]*(\\.\\d+)?\\b.*\\b(paid|received|spent|transferred|sent)\\b"),
        // passwords and PINs
        Regex("\\b(password|passwd|pwd|pin is|pin:|pin -)"),
    )

    fun matches(text: String): Boolean {
        val lower = text.lowercase()
        return PATTERNS.any { it.containsMatchIn(lower) } || text.split(Regex("\\s+")).any(::looksLikeSecret)
    }

    /** A mixed-case word with digits and symbols, or a long run of letters and digits like an API key. */
    private fun looksLikeSecret(raw: String): Boolean {
        val word = raw.trim('.', ',', '!', '?', ';', ':', ')', '(', '"', '\'')
        if (word.length < 8 || "://" in word || word.startsWith("www.")) return false
        val letters = word.count { it.isLetter() }
        val digits = word.count { it.isDigit() }
        val symbols = word.count { it in "!@#$%^&*_+=~?<>|\\" }
        val mixedCase = word.any { it.isUpperCase() } && word.any { it.isLowerCase() }
        if (letters > 0 && digits > 0 && symbols > 0 && mixedCase) return true
        return word.length >= 20 && letters >= 4 && digits >= 4 && word.none { it == '/' || it == '.' }
    }
}
