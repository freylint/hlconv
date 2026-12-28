package com.hlconv.alarm;

import android.app.Activity;
import android.app.AlertDialog;
import android.os.Bundle;
import android.view.View;
import android.widget.Button;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;
import java.util.Random;

/** Flashcard screen for studying the 12 factors of human error. */
public final class FlashcardActivity extends Activity {
    private static final String STATE_QUEUE_IDS = "queue_ids";
    private static final String STATE_INDEX = "current_index";
    private static final String STATE_SHOWING_BACK = "showing_back";
    private static final String STATE_MISSED_ONLY = "missed_only";
    private static final String STATE_COMPLETE = "session_complete";

    private FlashcardSession session;

    private TextView progressView;
    private View cardContainer;
    private View completeContainer;
    private TextView cardSideView;
    private TextView cardBadgeView;
    private TextView cardHeadingView;
    private TextView cardBodyView;
    private TextView completeSummaryView;

    private Button reviewAgainButton;
    private Button gotItButton;
    private Button prevButton;
    private Button flipButton;
    private Button nextButton;
    private Button filterButton;
    private Button modeButton;
    private Button reviewMissedButton;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_flashcards);

        FlashcardProgress savedProgress = FlashcardStore.loadProgress(this);
        session = new FlashcardSession(HumanErrorDeck.allCards(), savedProgress);

        if (savedInstanceState != null) {
            ArrayList<Integer> savedQueue = savedInstanceState.getIntegerArrayList(STATE_QUEUE_IDS);
            int savedIndex = savedInstanceState.getInt(STATE_INDEX, 0);
            boolean savedBack = savedInstanceState.getBoolean(STATE_SHOWING_BACK, false);
            boolean savedMissedOnly = savedInstanceState.getBoolean(STATE_MISSED_ONLY, false);
            boolean savedComplete = savedInstanceState.getBoolean(STATE_COMPLETE, false);
            session.restoreState(savedQueue, savedIndex, savedBack, savedMissedOnly, savedComplete);
        }

        progressView = findViewById(R.id.tv_flashcard_progress);
        cardContainer = findViewById(R.id.card_container);
        completeContainer = findViewById(R.id.complete_container);
        cardSideView = findViewById(R.id.tv_card_side);
        cardBadgeView = findViewById(R.id.tv_card_badge);
        cardHeadingView = findViewById(R.id.tv_card_heading);
        cardBodyView = findViewById(R.id.tv_card_body);
        completeSummaryView = findViewById(R.id.tv_complete_summary);

        reviewAgainButton = findViewById(R.id.btn_review_again);
        gotItButton = findViewById(R.id.btn_got_it);
        prevButton = findViewById(R.id.btn_prev_card);
        flipButton = findViewById(R.id.btn_flip_card);
        nextButton = findViewById(R.id.btn_next_card);
        filterButton = findViewById(R.id.btn_filter_cards);
        modeButton = findViewById(R.id.btn_toggle_mode);
        reviewMissedButton = findViewById(R.id.btn_review_missed);

        Button backButton = findViewById(R.id.btn_flashcards_back);
        Button listButton = findViewById(R.id.btn_flashcards_list);
        Button shuffleButton = findViewById(R.id.btn_shuffle_cards);
        Button resetButton = findViewById(R.id.btn_reset_progress);
        Button studyAgainButton = findViewById(R.id.btn_study_again);
        View cardContent = findViewById(R.id.card_content);

        backButton.setOnClickListener(v -> finish());
        listButton.setOnClickListener(v -> onOpenAllFactorsDialog());
        cardContainer.setOnClickListener(v -> onFlipCard());
        cardContent.setOnClickListener(v -> onFlipCard());
        flipButton.setOnClickListener(v -> onFlipCard());
        prevButton.setOnClickListener(v -> onPrevCard());
        nextButton.setOnClickListener(v -> onNextCard());
        gotItButton.setOnClickListener(v -> onGradeKnown());
        reviewAgainButton.setOnClickListener(v -> onGradeReviewAgain());
        shuffleButton.setOnClickListener(v -> onShuffleCards());
        filterButton.setOnClickListener(v -> onToggleFilter());
        modeButton.setOnClickListener(v -> onToggleMode());
        resetButton.setOnClickListener(v -> onConfirmReset());
        reviewMissedButton.setOnClickListener(v -> onReviewMissed());
        studyAgainButton.setOnClickListener(v -> onStudyAgain());

        refreshUi();
    }

    @Override
    protected void onSaveInstanceState(Bundle outState) {
        super.onSaveInstanceState(outState);
        outState.putIntegerArrayList(STATE_QUEUE_IDS, new ArrayList<>(session.queueIds()));
        outState.putInt(STATE_INDEX, session.currentIndex());
        outState.putBoolean(STATE_SHOWING_BACK, session.isShowingBack());
        outState.putBoolean(STATE_MISSED_ONLY, session.isMissedOnly());
        outState.putBoolean(STATE_COMPLETE, session.isSessionComplete());
    }

    private void onFlipCard() {
        session.flip();
        refreshUi();
    }

    private void onPrevCard() {
        session.previous();
        refreshUi();
    }

    private void onNextCard() {
        session.next();
        refreshUi();
    }

    private void onGradeKnown() {
        session.gradeKnown();
        FlashcardStore.saveProgress(this, session.progress());
        refreshUi();
    }

    private void onGradeReviewAgain() {
        session.gradeReviewAgain();
        FlashcardStore.saveProgress(this, session.progress());
        refreshUi();
    }

    private void onShuffleCards() {
        session.shuffle(new Random());
        refreshUi();
    }

    private void onToggleFilter() {
        session.setMissedOnly(!session.isMissedOnly());
        refreshUi();
    }

    private void onToggleMode() {
        session.setReverseMode(!session.isReverseMode());
        FlashcardStore.saveProgress(this, session.progress());
        refreshUi();
    }

    private void onReviewMissed() {
        session.setMissedOnly(true);
        refreshUi();
    }

    private void onStudyAgain() {
        session.setMissedOnly(false);
        session.restartSession();
        refreshUi();
    }

    private void onConfirmReset() {
        new AlertDialog.Builder(this)
                .setTitle(R.string.reset_dialog_title)
                .setMessage(R.string.reset_dialog_message)
                .setPositiveButton(R.string.btn_reset_progress, (dialog, which) -> {
                    session.resetAllProgress();
                    FlashcardStore.saveProgress(FlashcardActivity.this, session.progress());
                    refreshUi();
                })
                .setNegativeButton(R.string.btn_cancel, null)
                .show();
    }

    private void onOpenAllFactorsDialog() {
        List<Flashcard> cards = HumanErrorDeck.allCards();
        String[] labels = new String[cards.size()];
        FlashcardProgress progress = session.progress();
        for (int i = 0; i < cards.size(); i++) {
            Flashcard card = cards.get(i);
            String status = progress.isKnown(card.id)
                    ? getString(R.string.status_tag_known)
                    : getString(R.string.status_tag_learning);
            labels[i] = card.id + ". " + card.factor + " " + status;
        }

        new AlertDialog.Builder(this)
                .setTitle(R.string.all_factors_dialog_title)
                .setItems(labels, (dialog, which) -> {
                    session.jumpToCard(cards.get(which).id);
                    refreshUi();
                })
                .setNegativeButton(R.string.btn_close, null)
                .show();
    }

    private void refreshUi() {
        FlashcardProgress progress = session.progress();
        progressView.setText(getString(
                R.string.flashcard_progress_summary,
                session.currentPosition(),
                session.queueSize(),
                session.knownCount(),
                session.totalCardCount(),
                progress.accuracyPercent()));

        filterButton.setText(session.isMissedOnly()
                ? R.string.btn_filter_missed
                : R.string.btn_filter_all);
        modeButton.setText(session.isReverseMode()
                ? R.string.btn_mode_clue
                : R.string.btn_mode_term);

        Flashcard card = session.currentCard();
        boolean hasCard = card != null;

        cardContainer.setVisibility(hasCard ? View.VISIBLE : View.GONE);
        completeContainer.setVisibility(hasCard ? View.GONE : View.VISIBLE);

        reviewAgainButton.setEnabled(hasCard);
        gotItButton.setEnabled(hasCard);
        flipButton.setEnabled(hasCard);

        boolean hasQueue = session.queueSize() > 0;
        prevButton.setEnabled(hasQueue);
        nextButton.setEnabled(hasQueue);

        if (hasCard) {
            boolean showingBack = session.isShowingBack();
            boolean reverse = session.isReverseMode();
            cardSideView.setText(showingBack
                    ? R.string.card_side_back
                    : R.string.card_side_front);
            cardBadgeView.setText(getString(
                    R.string.card_factor_badge,
                    card.id,
                    session.totalCardCount(),
                    progress.isKnown(card.id)
                            ? getString(R.string.status_tag_known)
                            : getString(R.string.status_tag_learning)));
            cardHeadingView.setText(showingBack
                    ? card.backHeading(reverse)
                    : card.frontHeading(reverse));
            cardBodyView.setText(showingBack
                    ? card.backBody(reverse)
                    : card.frontBody(reverse));
            flipButton.setText(showingBack
                    ? R.string.btn_show_front
                    : R.string.btn_show_answer);
        } else {
            int unmastered = session.unmasteredCount();
            if (unmastered == 0) {
                completeSummaryView.setText(getString(
                        R.string.flashcards_complete_all_known,
                        session.totalCardCount(),
                        progress.accuracyPercent()));
                reviewMissedButton.setVisibility(View.GONE);
            } else {
                completeSummaryView.setText(getString(
                        R.string.flashcards_complete_summary,
                        session.knownCount(),
                        session.totalCardCount(),
                        unmastered,
                        progress.accuracyPercent()));
                reviewMissedButton.setVisibility(View.VISIBLE);
            }
        }
    }
}
