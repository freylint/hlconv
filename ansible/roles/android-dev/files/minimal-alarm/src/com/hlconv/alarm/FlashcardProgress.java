package com.hlconv.alarm;

import java.util.Collections;
import java.util.Set;
import java.util.TreeSet;

/** Immutable study progress for the 12-factor flashcards. */
public final class FlashcardProgress {
    private static final String HEADER = "v1";

    private final Set<Integer> knownIds;
    public final int totalReviews;
    public final int totalCorrect;
    public final boolean reverseMode;

    public FlashcardProgress(
            Set<Integer> knownIds,
            int totalReviews,
            int totalCorrect,
            boolean reverseMode) {
        Set<Integer> sorted = new TreeSet<>();
        if (knownIds != null) {
            sorted.addAll(knownIds);
        }
        this.knownIds = Collections.unmodifiableSet(sorted);
        int safeReviews = Math.max(0, totalReviews);
        int safeCorrect = Math.max(0, Math.min(totalCorrect, safeReviews));
        this.totalReviews = safeReviews;
        this.totalCorrect = safeCorrect;
        this.reverseMode = reverseMode;
    }

    /** Return a clean starting progress state. */
    public static FlashcardProgress empty() {
        return new FlashcardProgress(Collections.emptySet(), 0, 0, false);
    }

    /** Return the sorted unmodifiable set of known card IDs. */
    public Set<Integer> knownIds() {
        return knownIds;
    }

    /** Return true when the given card ID is marked known. */
    public boolean isKnown(int id) {
        return knownIds.contains(id);
    }

    /** Return how many cards are marked known. */
    public int knownCount() {
        return knownIds.size();
    }

    /** Return rounded accuracy percentage (0 when no reviews yet). */
    public int accuracyPercent() {
        if (totalReviews <= 0) {
            return 0;
        }
        return (int) Math.round((totalCorrect * 100.0) / totalReviews);
    }

    /** Return a new progress object with this card marked known. */
    public FlashcardProgress markKnown(int id, Set<Integer> validIds) {
        Set<Integer> next = new TreeSet<>(knownIds);
        if (validIds != null && validIds.contains(id)) {
            next.add(id);
        }
        return new FlashcardProgress(next, totalReviews + 1, totalCorrect + 1, reverseMode);
    }

    /** Return a new progress object with this card marked missed. */
    public FlashcardProgress markMissed(int id, Set<Integer> validIds) {
        Set<Integer> next = new TreeSet<>(knownIds);
        if (validIds != null && validIds.contains(id)) {
            next.remove(id);
        }
        return new FlashcardProgress(next, totalReviews + 1, totalCorrect, reverseMode);
    }

    /** Return a new progress object with reverseMode updated. */
    public FlashcardProgress withReverseMode(boolean reverse) {
        return new FlashcardProgress(knownIds, totalReviews, totalCorrect, reverse);
    }

    /** Clear known cards and review counts while keeping the study mode. */
    public FlashcardProgress reset() {
        return new FlashcardProgress(Collections.emptySet(), 0, 0, reverseMode);
    }

    /** Encode progress as plain text for SharedPreferences. */
    public String serialize() {
        StringBuilder ids = new StringBuilder();
        boolean first = true;
        for (Integer id : knownIds) {
            if (!first) {
                ids.append(',');
            }
            ids.append(id);
            first = false;
        }
        return HEADER
                + "\nknown="
                + ids
                + "\nreviews="
                + totalReviews
                + "\ncorrect="
                + totalCorrect
                + "\nreverse="
                + reverseMode;
    }

    /** Decode saved progress text, ignoring invalid lines and unknown IDs. */
    public static FlashcardProgress deserialize(String raw, Set<Integer> validIds) {
        if (raw == null || raw.trim().isEmpty()) {
            return empty();
        }
        Set<Integer> known = new TreeSet<>();
        int reviews = 0;
        int correct = 0;
        boolean reverse = false;

        String[] lines = raw.split("\n");
        for (String line : lines) {
            String trimmed = line.trim();
            if (trimmed.isEmpty() || HEADER.equals(trimmed)) {
                continue;
            }
            int eq = trimmed.indexOf('=');
            if (eq <= 0) {
                continue;
            }
            String key = trimmed.substring(0, eq).trim();
            String val = trimmed.substring(eq + 1).trim();
            switch (key) {
                case "known":
                    if (!val.isEmpty()) {
                        for (String part : val.split(",")) {
                            String token = part.trim();
                            if (token.isEmpty()) {
                                continue;
                            }
                            try {
                                int id = Integer.parseInt(token);
                                if (validIds == null || validIds.contains(id)) {
                                    known.add(id);
                                }
                            } catch (NumberFormatException ignored) {
                                // Skip bad tokens.
                            }
                        }
                    }
                    break;
                case "reviews":
                    reviews = parseNonNegativeInt(val, 0);
                    break;
                case "correct":
                    correct = parseNonNegativeInt(val, 0);
                    break;
                case "reverse":
                    reverse = "true".equalsIgnoreCase(val);
                    break;
                default:
                    break;
            }
        }
        return new FlashcardProgress(known, reviews, correct, reverse);
    }

    private static int parseNonNegativeInt(String value, int fallback) {
        try {
            return Math.max(0, Integer.parseInt(value));
        } catch (NumberFormatException e) {
            return fallback;
        }
    }
}
