package com.hlconv.alarm;

import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Random;
import java.util.Set;

/** Pure Java session state for studying the 12-factor flashcards. */
public final class FlashcardSession {
    private final List<Flashcard> deck;
    private final Map<Integer, Flashcard> byId;
    private final Set<Integer> validIds;
    private final List<Flashcard> queue = new ArrayList<>();

    private FlashcardProgress progress;
    private int currentIndex = 0;
    private boolean showingBack = false;
    private boolean missedOnly = false;
    private boolean sessionComplete = false;

    public FlashcardSession(List<Flashcard> deck, FlashcardProgress initialProgress) {
        if (deck == null || deck.isEmpty()) {
            throw new IllegalArgumentException("deck must not be empty");
        }
        this.deck = Collections.unmodifiableList(new ArrayList<>(deck));
        Map<Integer, Flashcard> map = new LinkedHashMap<>();
        Set<Integer> ids = new LinkedHashSet<>();
        for (Flashcard card : this.deck) {
            map.put(card.id, card);
            ids.add(card.id);
        }
        this.byId = Collections.unmodifiableMap(map);
        this.validIds = Collections.unmodifiableSet(ids);
        this.progress = initialProgress != null ? initialProgress : FlashcardProgress.empty();
        rebuildQueue(false);
    }

    /** Return the active card, or null when the session is complete or empty. */
    public Flashcard currentCard() {
        if (sessionComplete || queue.isEmpty() || currentIndex < 0 || currentIndex >= queue.size()) {
            return null;
        }
        return queue.get(currentIndex);
    }

    public boolean isShowingBack() {
        return showingBack;
    }

    public boolean isMissedOnly() {
        return missedOnly;
    }

    public boolean isSessionComplete() {
        return sessionComplete;
    }

    public boolean isReverseMode() {
        return progress.reverseMode;
    }

    public FlashcardProgress progress() {
        return progress;
    }

    /** Return 1-based card position, or 0 when empty or complete. */
    public int currentPosition() {
        if (sessionComplete || queue.isEmpty()) {
            return 0;
        }
        return currentIndex + 1;
    }

    /** Return 0-based index into the active queue. */
    public int currentIndex() {
        return currentIndex;
    }

    public int queueSize() {
        return queue.size();
    }

    public int totalCardCount() {
        return deck.size();
    }

    public int knownCount() {
        int count = 0;
        for (Flashcard card : deck) {
            if (progress.isKnown(card.id)) {
                count++;
            }
        }
        return count;
    }

    public int unmasteredCount() {
        return deck.size() - knownCount();
    }

    /** Return the ordered card IDs currently in the queue. */
    public List<Integer> queueIds() {
        List<Integer> ids = new ArrayList<>(queue.size());
        for (Flashcard card : queue) {
            ids.add(card.id);
        }
        return Collections.unmodifiableList(ids);
    }

    /** Flip between front and back of the current card. */
    public void flip() {
        if (currentCard() != null) {
            showingBack = !showingBack;
        }
    }

    /** Move to the next card (wraps around) and show its front. */
    public void next() {
        if (queue.isEmpty()) {
            return;
        }
        sessionComplete = false;
        currentIndex = (currentIndex + 1) % queue.size();
        showingBack = false;
    }

    /** Move to the previous card (wraps around) and show its front. */
    public void previous() {
        if (queue.isEmpty()) {
            return;
        }
        sessionComplete = false;
        currentIndex = (currentIndex - 1 + queue.size()) % queue.size();
        showingBack = false;
    }

    /** Jump straight to a card by ID, exiting missed-only filter if needed. */
    public boolean jumpToCard(int cardId) {
        if (!byId.containsKey(cardId)) {
            return false;
        }
        int idx = indexOfCardId(queue, cardId);
        if (idx < 0 && missedOnly) {
            missedOnly = false;
            rebuildQueue(false);
            idx = indexOfCardId(queue, cardId);
        }
        if (idx < 0) {
            return false;
        }
        currentIndex = idx;
        showingBack = false;
        sessionComplete = false;
        return true;
    }

    /** Mark the current card as known and advance the session. */
    public void gradeKnown() {
        Flashcard card = currentCard();
        if (card == null) {
            return;
        }
        progress = progress.markKnown(card.id, validIds);
        showingBack = false;

        if (missedOnly) {
            removeAllById(card.id);
            if (queue.isEmpty()) {
                currentIndex = 0;
                sessionComplete = true;
            } else if (currentIndex >= queue.size()) {
                currentIndex = 0;
            }
            return;
        }

        if (currentIndex + 1 < queue.size()) {
            currentIndex++;
        } else {
            sessionComplete = true;
        }
    }

    /** Mark the current card for review again and advance. */
    public void gradeReviewAgain() {
        Flashcard card = currentCard();
        if (card == null) {
            return;
        }
        progress = progress.markMissed(card.id, validIds);
        showingBack = false;

        if (missedOnly) {
            currentIndex = (currentIndex + 1) % queue.size();
            return;
        }

        if (currentIndex < queue.size() - 1) {
            if (!hasCardAfterIndex(card.id, currentIndex)) {
                queue.add(card);
            }
            currentIndex++;
        } else {
            sessionComplete = true;
        }
    }

    /** Rebuild the filtered queue, shuffle it, and start from index 0. */
    public void shuffle(Random random) {
        Random rng = random != null ? random : new Random();
        rebuildQueue(false);
        Collections.shuffle(queue, rng);
        currentIndex = 0;
        showingBack = false;
        sessionComplete = queue.isEmpty();
    }

    /** Switch between all cards and missed/unmastered cards only. */
    public void setMissedOnly(boolean missedOnly) {
        this.missedOnly = missedOnly;
        rebuildQueue(false);
    }

    /** Switch between term-first and clue-first study modes. */
    public void setReverseMode(boolean reverseMode) {
        progress = progress.withReverseMode(reverseMode);
        showingBack = false;
    }

    /** Restart the current mode from the first card. */
    public void restartSession() {
        rebuildQueue(false);
    }

    /** Clear all saved mastery progress and restart in All mode. */
    public void resetAllProgress() {
        progress = progress.reset();
        missedOnly = false;
        rebuildQueue(false);
    }

    /** Restore queue, index, and flags from saved UI state. */
    public void restoreState(
            List<Integer> savedQueueIds,
            int savedIndex,
            boolean savedShowingBack,
            boolean savedMissedOnly,
            boolean savedComplete) {
        this.missedOnly = savedMissedOnly;
        queue.clear();
        if (savedQueueIds != null) {
            for (Integer id : savedQueueIds) {
                Flashcard card = byId.get(id);
                if (card != null && (!savedMissedOnly || !progress.isKnown(card.id))) {
                    queue.add(card);
                }
            }
        }
        if (queue.isEmpty()) {
            rebuildQueue(savedComplete);
            if (!queue.isEmpty()) {
                this.currentIndex = Math.max(0, Math.min(savedIndex, queue.size() - 1));
                this.showingBack = !sessionComplete && savedShowingBack;
            }
            return;
        }
        this.sessionComplete = savedComplete;
        this.currentIndex = Math.max(0, Math.min(savedIndex, queue.size() - 1));
        this.showingBack = !savedComplete && savedShowingBack;
    }

    private void rebuildQueue(boolean preserveComplete) {
        queue.clear();
        for (Flashcard card : deck) {
            if (!missedOnly || !progress.isKnown(card.id)) {
                queue.add(card);
            }
        }
        currentIndex = 0;
        showingBack = false;
        sessionComplete = queue.isEmpty() || preserveComplete;
    }

    private void removeAllById(int cardId) {
        for (int i = queue.size() - 1; i >= 0; i--) {
            if (queue.get(i).id == cardId) {
                queue.remove(i);
                if (i < currentIndex) {
                    currentIndex--;
                }
            }
        }
    }

    private boolean hasCardAfterIndex(int cardId, int afterIndex) {
        for (int i = afterIndex + 1; i < queue.size(); i++) {
            if (queue.get(i).id == cardId) {
                return true;
            }
        }
        return false;
    }

    private static int indexOfCardId(List<Flashcard> cards, int cardId) {
        for (int i = 0; i < cards.size(); i++) {
            if (cards.get(i).id == cardId) {
                return i;
            }
        }
        return -1;
    }
}
