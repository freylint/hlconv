package com.hlconv.alarm;

import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

/** Holds the 12 factors of human error ("Dirty Dozen") flashcard deck. */
public final class HumanErrorDeck {
    public static final int FACTOR_COUNT = 12;

    private static final List<Flashcard> CARDS = Collections.unmodifiableList(Arrays.asList(
            new Flashcard(
                    1,
                    "Lack of Communication",
                    "Key facts are not shared clearly, or someone assumes others already know.",
                    "One shift leaves a task half done and forgets to tell the next shift.",
                    "Write down handoffs, repeat back key steps, and ask when unsure."),
            new Flashcard(
                    2,
                    "Complacency",
                    "Feeling too safe after doing a routine job many times, so you stop looking closely.",
                    "Signing off a checklist from memory without checking each item.",
                    "Expect to find a fault, use the checklist every time, and never sign what you did not check."),
            new Flashcard(
                    3,
                    "Lack of Knowledge",
                    "Missing the training, skills, or facts needed to do a task right.",
                    "Guessing how a new tool or system works instead of reading the manual.",
                    "Check the current manual, ask a trained person, and keep learning."),
            new Flashcard(
                    4,
                    "Distraction",
                    "Something pulls your mind away from the task you are doing.",
                    "Stopping mid-step to answer a phone call, then missing a bolt when you return.",
                    "Finish the step or mark where you stopped, then go back three steps when you return."),
            new Flashcard(
                    5,
                    "Lack of Teamwork",
                    "People do not work together toward the same goal or fail to share roles.",
                    "Two people each think the other checked a part, so nobody checks it.",
                    "Assign clear roles, speak up as a group, and double-check shared work."),
            new Flashcard(
                    6,
                    "Fatigue",
                    "Being worn out from poor sleep, long hours, or heavy work so your thinking slows.",
                    "Misreading a number at the end of a long night shift.",
                    "Take breaks, sleep well, watch for signs in others, and get a second check when tired."),
            new Flashcard(
                    7,
                    "Lack of Resources",
                    "Not having the right tools, parts, manuals, or staff to do the job safely.",
                    "Using the wrong wrench because the right one is broken or missing.",
                    "Check that tools and parts are ready before starting, and report shortages right away."),
            new Flashcard(
                    8,
                    "Pressure",
                    "Feeling pushed by tight deadlines, schedules, or your own urge to hurry.",
                    "Skipping a test step so a job finishes on time.",
                    "Ask for help or more time, and never trade safety for speed."),
            new Flashcard(
                    9,
                    "Lack of Assertiveness",
                    "Staying quiet when you see a problem or feel unsure about an order.",
                    "Seeing a teammate skip a step and saying nothing to avoid an argument.",
                    "Speak up clearly and calmly when something looks wrong, and back others who do."),
            new Flashcard(
                    10,
                    "Stress",
                    "Mental or physical strain from work, home, or emergencies that clouds judgment.",
                    "Making a hasty mistake while worrying about a personal problem or a sudden crisis.",
                    "Pause and take a breath, talk it out, ask for support, and step back if needed."),
            new Flashcard(
                    11,
                    "Lack of Awareness",
                    "Missing the big picture or failing to notice how your step affects everything around you.",
                    "Not noticing a warning tag or a hazard nearby while focused on one small part.",
                    "Step back, look at the whole job, think through what could go wrong, and check with others."),
            new Flashcard(
                    12,
                    "Norms",
                    "Unwritten group habits or shortcuts that replace the real rules.",
                    "Skipping a safety step because everyone says that is how we always do it here.",
                    "Follow the written procedure even when shortcuts feel normal, and challenge bad habits.")));

    private static final Set<Integer> VALID_IDS;

    static {
        Set<Integer> ids = new LinkedHashSet<>();
        for (Flashcard card : CARDS) {
            ids.add(card.id);
        }
        VALID_IDS = Collections.unmodifiableSet(ids);
    }

    private HumanErrorDeck() {}

    /** Return all 12 flashcards in order. */
    public static List<Flashcard> allCards() {
        return CARDS;
    }

    /** Return the unmodifiable set of valid card IDs (1 through 12). */
    public static Set<Integer> validIds() {
        return VALID_IDS;
    }

    /** Find one card by ID, or return null if not found. */
    public static Flashcard findById(int id) {
        for (Flashcard card : CARDS) {
            if (card.id == id) {
                return card;
            }
        }
        return null;
    }
}
