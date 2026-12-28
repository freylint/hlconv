package com.hlconv.alarm;

/** One flashcard for a human error factor. */
public final class Flashcard {
    public final int id;
    public final String factor;
    public final String meaning;
    public final String example;
    public final String countermeasure;

    public Flashcard(
            int id,
            String factor,
            String meaning,
            String example,
            String countermeasure) {
        if (id < 1) {
            throw new IllegalArgumentException("id must be >= 1");
        }
        this.id = id;
        this.factor = requireText(factor, "factor");
        this.meaning = requireText(meaning, "meaning");
        this.example = requireText(example, "example");
        this.countermeasure = requireText(countermeasure, "countermeasure");
    }

    private static String requireText(String value, String fieldName) {
        if (value == null) {
            throw new IllegalArgumentException(fieldName + " must not be null");
        }
        String trimmed = value.trim();
        if (trimmed.isEmpty()) {
            throw new IllegalArgumentException(fieldName + " must not be blank");
        }
        return trimmed;
    }

    /** Return the heading shown on the front of the card. */
    public String frontHeading(boolean reverseMode) {
        return reverseMode ? "Which of the 12 factors is this?" : factor;
    }

    /** Return the prompt or clue shown on the front of the card. */
    public String frontBody(boolean reverseMode) {
        if (!reverseMode) {
            return "What does this factor mean, and how do you guard against it?";
        }
        return meaning + "\n\nExample:\n" + example;
    }

    /** Return the heading shown on the back of the card. */
    public String backHeading(boolean reverseMode) {
        return factor;
    }

    /** Return the answer details shown on the back of the card. */
    public String backBody(boolean reverseMode) {
        if (!reverseMode) {
            return "Meaning:\n"
                    + meaning
                    + "\n\nExample:\n"
                    + example
                    + "\n\nSafety net:\n"
                    + countermeasure;
        }
        return "Safety net:\n" + countermeasure + "\n\nMeaning:\n" + meaning;
    }
}
