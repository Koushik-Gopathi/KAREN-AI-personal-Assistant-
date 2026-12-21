package com.whatsapp;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Person;
import android.app.RemoteInput;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** am broadcast -f 0x20 -n com.whatsapp/.Post --es chat "Class group" --es sender Rahul --es text "hi" */
public class Post extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        String chat = intent.getStringExtra("chat");
        String sender = intent.getStringExtra("sender");
        String text = intent.getStringExtra("text");
        NotificationManager nm = context.getSystemService(NotificationManager.class);
        nm.createNotificationChannel(new NotificationChannel("chats", "Chats", NotificationManager.IMPORTANCE_HIGH));
        PendingIntent reply = PendingIntent.getBroadcast(context, chat.hashCode(),
                new Intent(context, Reply.class).putExtra("chat", chat),
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_MUTABLE);
        Notification.Action action = new Notification.Action.Builder(null, "Reply", reply)
                .addRemoteInput(new RemoteInput.Builder("key_text_reply").setLabel("Reply").build())
                .build();
        Notification.MessagingStyle style = new Notification.MessagingStyle(new Person.Builder().setName("You").build())
                .setConversationTitle(chat)
                .setGroupConversation(true)
                .addMessage(text, System.currentTimeMillis(), new Person.Builder().setName(sender).build());
        Notification n = new Notification.Builder(context, "chats")
                .setSmallIcon(android.R.drawable.sym_action_chat)
                .setContentTitle(chat)
                .setContentText(sender + ": " + text)
                .setStyle(style)
                .addAction(action)
                .build();
        nm.notify(chat.hashCode(), n);
    }
}
