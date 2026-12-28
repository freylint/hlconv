package com.hlconv.alarm;

import android.content.Context;
import android.content.SharedPreferences;

/** Saves and loads 12-factor flashcard progress in SharedPreferences. */
public final class FlashcardStore {
    private static final String PREFS_NAME = "minimal_alarm_flashcards_prefs";
    private static final String KEY_PROGRESS = "progress_v1";

    private FlashcardStore() {}

    private static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
    }

    /** Load saved flashcard progress, or return an empty state if none exists. */
    public static synchronized FlashcardProgress loadProgress(Context context) {
        String raw = prefs(context).getString(KEY_PROGRESS, "");
        return FlashcardProgress.deserialize(raw, HumanErrorDeck.validIds());
    }

    /** Persist flashcard progress to SharedPreferences. */
    public static synchronized void saveProgress(Context context, FlashcardProgress progress) {
        if (progress == null) {
            return;
        }
        prefs(context).edit().putString(KEY_PROGRESS, progress.serialize()).apply();
    }
}
