package com.koushik.anvi.messages

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import java.io.File

/**
 * Kept messages, the chats and people seen (names only, for the last 7 days), the Chosen chats and the names the
 * user goes by, in a SQLite file under noBackupFilesDir, so none of it goes to cloud backup. Only the
 * `:messages` process opens it (the notification listener and [MessagesService]), so two processes never
 * write to it; both call it from [MessageWork]'s thread, never the main one.
 */
class MessageStore private constructor(context: Context) : SQLiteOpenHelper(
    context, File(context.noBackupFilesDir, "karen_messages.db").absolutePath, null, 3,
) {
    companion object {
        /** At most this many chat names are remembered, the most recently seen. */
        const val MAX_CHATS_SEEN = 200

        @Volatile
        private var instance: MessageStore? = null

        fun get(context: Context): MessageStore =
            instance ?: synchronized(this) {
                instance ?: MessageStore(context.applicationContext).also { instance = it }
            }
    }

    override fun onCreate(db: SQLiteDatabase) {
        // AUTOINCREMENT so ids are never reused after "forget my messages": Dart reads "after id N".
        db.execSQL(
            """CREATE TABLE messages (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                key TEXT NOT NULL UNIQUE,
                app TEXT NOT NULL,
                chat TEXT NOT NULL,
                sender TEXT NOT NULL,
                sender_address TEXT,
                text TEXT NOT NULL,
                posted_at INTEGER NOT NULL,
                is_group INTEGER NOT NULL,
                mentions_user INTEGER NOT NULL,
                reply_key TEXT
            )""",
        )
        db.execSQL("CREATE INDEX messages_posted_at ON messages(posted_at)")
        db.execSQL("CREATE TABLE chats_seen (name TEXT PRIMARY KEY, app TEXT NOT NULL, last_seen INTEGER NOT NULL)")
        db.execSQL("CREATE TABLE chosen (name TEXT PRIMARY KEY)")
        createUserNames(db)
        createPeopleSeen(db)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion < 2) createUserNames(db)
        if (oldVersion < 3) createPeopleSeen(db)
    }

    /** Apart from chats_seen, which doesn't tell a person from a group, or from an email sender, of the same name. */
    private fun createPeopleSeen(db: SQLiteDatabase) =
        db.execSQL("CREATE TABLE people_seen (name TEXT PRIMARY KEY, last_seen INTEGER NOT NULL)")

    private fun createUserNames(db: SQLiteDatabase) = db.execSQL("CREATE TABLE user_names (name TEXT PRIMARY KEY)")

    /** Appends the messages not already stored (a repost carries the earlier ones again). */
    @Synchronized
    fun add(messages: List<KeptMessage>) {
        val db = writableDatabase
        db.beginTransaction()
        try {
            for (m in messages) {
                val row = ContentValues().apply {
                    put("key", m.key)
                    put("app", m.app)
                    put("chat", m.chat)
                    put("sender", m.sender)
                    put("sender_address", m.senderAddress)
                    put("text", m.text)
                    put("posted_at", m.postedAt)
                    put("is_group", if (m.isGroup) 1 else 0)
                    put("mentions_user", if (m.mentionsUser) 1 else 0)
                    put("reply_key", m.replyKey)
                }
                db.insertWithOnConflict("messages", null, row, SQLiteDatabase.CONFLICT_IGNORE)
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    @Synchronized
    fun recordChatSeen(name: String, app: String, at: Long) {
        val row = ContentValues().apply {
            put("name", name)
            put("app", app)
            put("last_seen", at)
        }
        writableDatabase.insertWithOnConflict("chats_seen", null, row, SQLiteDatabase.CONFLICT_REPLACE)
    }

    /** The person of a WhatsApp chat with one person. */
    @Synchronized
    fun recordPersonSeen(name: String, at: Long) {
        val row = ContentValues().apply {
            put("name", name)
            put("last_seen", at)
        }
        writableDatabase.insertWithOnConflict("people_seen", null, row, SQLiteDatabase.CONFLICT_REPLACE)
    }

    /** Deletes messages posted before [cutoff], and names not seen since then (keeping at most [MAX_CHATS_SEEN] of each kind). */
    @Synchronized
    fun prune(cutoff: Long) {
        val db = writableDatabase
        db.delete("messages", "posted_at < ?", arrayOf(cutoff.toString()))
        for (names in listOf("chats_seen", "people_seen")) {
            db.delete(names, "last_seen < ?", arrayOf(cutoff.toString()))
            db.execSQL("DELETE FROM $names WHERE name NOT IN (SELECT name FROM $names ORDER BY last_seen DESC LIMIT $MAX_CHATS_SEEN)")
        }
    }

    /** Messages stored after [afterId], oldest first, as the channel sends them. */
    @Synchronized
    fun after(afterId: Long, replyAvailable: (String) -> Boolean): List<Map<String, Any>> {
        val out = mutableListOf<Map<String, Any>>()
        readableDatabase.rawQuery(
            "SELECT id, app, chat, sender, text, posted_at, is_group, mentions_user, reply_key " +
                "FROM messages WHERE id > ? ORDER BY id",
            arrayOf(afterId.toString()),
        ).use { c ->
            while (c.moveToNext()) {
                val row = mutableMapOf<String, Any>(
                    "id" to c.getLong(0),
                    "app" to c.getString(1),
                    "chat" to c.getString(2),
                    "sender" to c.getString(3),
                    "text" to c.getString(4),
                    "postedAt" to c.getLong(5),
                    "isGroup" to (c.getInt(6) == 1),
                    "mentionsUser" to (c.getInt(7) == 1),
                )
                val replyKey = if (c.isNull(8)) null else c.getString(8)
                if (replyKey != null && replyAvailable(replyKey)) row["replyKey"] = replyKey
                out.add(row)
            }
        }
        return out
    }

    @Synchronized
    fun chatsSeen(): List<String> =
        readableDatabase.rawQuery("SELECT name FROM chats_seen ORDER BY last_seen DESC", null).use { c ->
            generateSequence { if (c.moveToNext()) c.getString(0) else null }.toList()
        }

    /** The people of WhatsApp chats seen, newest first, as the channel sends them. */
    @Synchronized
    fun peopleSeen(): List<Map<String, Any>> =
        readableDatabase.rawQuery("SELECT name, last_seen FROM people_seen ORDER BY last_seen DESC", null).use { c ->
            generateSequence { if (c.moveToNext()) mapOf<String, Any>("name" to c.getString(0), "at" to c.getLong(1)) else null }.toList()
        }

    @Synchronized
    fun chosen(): List<String> =
        readableDatabase.rawQuery("SELECT name FROM chosen ORDER BY name", null).use { c ->
            generateSequence { if (c.moveToNext()) c.getString(0) else null }.toList()
        }

    /** Replaces the Chosen chats, and deletes kept messages from chats that are no longer chosen. */
    @Synchronized
    fun setChosen(names: List<String>, filter: MessageFilter) {
        val chosen = names.map { it.trim() }.filter { it.isNotEmpty() }.distinct()
        val db = writableDatabase
        db.beginTransaction()
        try {
            db.delete("chosen", null, null)
            for (name in chosen) db.insert("chosen", null, ContentValues().apply { put("name", name) })
            val dropped = mutableListOf<Long>()
            db.rawQuery("SELECT id, chat, sender_address, app FROM messages", null).use { c ->
                while (c.moveToNext()) {
                    val address = if (c.isNull(2)) null else c.getString(2)
                    val isEmail = c.getString(3) != "whatsapp"
                    if (!filter.isChosen(c.getString(1), address, chosen, isEmail)) dropped.add(c.getLong(0))
                }
            }
            for (id in dropped) db.delete("messages", "id = ?", arrayOf(id.toString()))
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    /** "Forget my messages": every kept message, and the names of the chats and people seen. */
    @Synchronized
    fun forgetMessages() {
        writableDatabase.delete("messages", null, null)
        writableDatabase.delete("chats_seen", null, null)
        writableDatabase.delete("people_seen", null, null)
    }

    @Synchronized
    fun userNames(): List<String> =
        readableDatabase.rawQuery("SELECT name FROM user_names ORDER BY name", null).use { c ->
            generateSequence { if (c.moveToNext()) c.getString(0) else null }.toList()
        }

    /** Replaces the names the user goes by (told by voice), for noticing mentions in groups. */
    @Synchronized
    fun setUserNames(names: List<String>) {
        val db = writableDatabase
        db.beginTransaction()
        try {
            db.delete("user_names", null, null)
            for (name in names.map { it.trim() }.filter { it.isNotEmpty() }.distinct()) {
                db.insert("user_names", null, ContentValues().apply { put("name", name) })
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }
}
