package com.koushik.anvi.messages

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import java.io.File

/**
 * Kept messages, the chats seen (names only) and the Chosen chats, in a SQLite file under
 * noBackupFilesDir, so none of it goes to cloud backup. Shared by the notification listener and the
 * `karen/messages` channel, which run in the same process.
 */
class MessageStore private constructor(context: Context) : SQLiteOpenHelper(
    context, File(context.noBackupFilesDir, "karen_messages.db").absolutePath, null, 1,
) {
    companion object {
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
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {}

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

    /** Deletes messages posted before [cutoff]. */
    @Synchronized
    fun prune(cutoff: Long) {
        writableDatabase.delete("messages", "posted_at < ?", arrayOf(cutoff.toString()))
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
            db.rawQuery("SELECT id, chat, sender_address FROM messages", null).use { c ->
                while (c.moveToNext()) {
                    val address = if (c.isNull(2)) null else c.getString(2)
                    if (!filter.isChosen(c.getString(1), address, chosen)) dropped.add(c.getLong(0))
                }
            }
            for (id in dropped) db.delete("messages", "id = ?", arrayOf(id.toString()))
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    @Synchronized
    fun forgetMessages() {
        writableDatabase.delete("messages", null, null)
    }
}
