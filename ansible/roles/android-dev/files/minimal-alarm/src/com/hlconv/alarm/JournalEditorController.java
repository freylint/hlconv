package com.hlconv.alarm;

import android.app.Activity;
import android.app.AlertDialog;
import android.text.Editable;
import android.text.TextWatcher;
import android.view.MotionEvent;
import android.widget.Button;
import android.widget.EditText;
import android.widget.TextView;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Manages the journal editor box, draft state, and GitHub load and save calls. */
public final class JournalEditorController {
    private final Activity activity;
    private final TextView titleView;
    private final TextView statusView;
    private final EditText editorInput;
    private final Button loadButton;
    private final Button saveButton;
    private final JournalEditorState editorState;
    private final ExecutorService editorExecutor = Executors.newSingleThreadExecutor();
    private String activeFilePath;
    private boolean suppressEditorWatcher = false;

    public JournalEditorController(
            Activity activity,
            TextView titleView,
            TextView statusView,
            EditText editorInput,
            Button loadButton,
            Button saveButton) {
        this.activity = activity;
        this.titleView = titleView;
        this.statusView = statusView;
        this.editorInput = editorInput;
        this.loadButton = loadButton;
        this.saveButton = saveButton;

        JournalSyncConfig config = JournalSyncStore.loadConfig(activity);
        this.activeFilePath = config.filePath;
        this.editorState = JournalEditorStore.load(activity, config);

        setEditorTextSilently(editorState.getCurrentContent());

        // Keep vertical drags inside the box instead of scrolling the whole screen.
        editorInput.setOnTouchListener((v, event) -> {
            if (v.hasFocus() && v.getParent() != null) {
                int action = event.getActionMasked();
                boolean disallow = action != MotionEvent.ACTION_UP
                        && action != MotionEvent.ACTION_CANCEL;
                v.getParent().requestDisallowInterceptTouchEvent(disallow);
            }
            return false;
        });

        editorInput.addTextChangedListener(new TextWatcher() {
            @Override
            public void beforeTextChanged(CharSequence s, int start, int count, int after) {}

            @Override
            public void onTextChanged(CharSequence s, int start, int before, int count) {}

            @Override
            public void afterTextChanged(Editable s) {
                if (suppressEditorWatcher) {
                    return;
                }
                editorState.onTextChanged(s == null ? "" : s.toString());
                refreshUi();
            }
        });

        loadButton.setOnClickListener(v -> onLoadClicked());
        saveButton.setOnClickListener(v -> saveToGitHub());
        refreshUi();
    }

    public boolean isLoaded() {
        return editorState.isLoaded();
    }

    public void loadFromGitHub() {
        if (!editorState.canLoad()) {
            return;
        }
        editorState.onLoadStarted();
        refreshUi();
        editorExecutor.execute(() -> {
            JournalSyncManager.EditorLoadOutcome outcome =
                    JournalSyncManager.loadJournalDocument(activity);
            activity.runOnUiThread(() -> {
                if (isActivityGone()) {
                    return;
                }
                if (outcome.success) {
                    editorState.onLoadSucceeded(outcome.targetKey, outcome.content, outcome.sha);
                    setEditorTextSilently(outcome.content);
                    JournalEditorStore.save(activity, editorState);
                } else {
                    editorState.onLoadFailed(outcome.errorMessage);
                }
                refreshUi();
            });
        });
    }

    public void saveToGitHub() {
        if (!editorState.canSave()) {
            return;
        }
        String contentToSave = editorState.getCurrentContent();
        String expectedSha = editorState.getSha();
        editorState.onSaveStarted();
        refreshUi();
        editorExecutor.execute(() -> {
            JournalSyncManager.EditorSaveOutcome outcome =
                    JournalSyncManager.saveJournalDocument(
                            activity,
                            contentToSave,
                            expectedSha);
            activity.runOnUiThread(() -> {
                if (isActivityGone()) {
                    return;
                }
                if (outcome.success) {
                    editorState.onSaveSucceeded(
                            outcome.savedContent,
                            outcome.newSha,
                            outcome.commitSha);
                    JournalEditorStore.save(activity, editorState);
                } else {
                    editorState.onSaveFailed(outcome.errorMessage);
                }
                refreshUi();
            });
        });
    }

    /** Update the cached file path and clear the draft if the target file changed. */
    public void onTargetChanged(JournalSyncConfig nextConfig) {
        if (nextConfig != null) {
            activeFilePath = nextConfig.filePath;
            if (editorState.onTargetChanged(nextConfig.targetKey())) {
                JournalEditorStore.clear(activity);
                setEditorTextSilently("");
            }
        }
        refreshUi();
    }

    public void saveDraft() {
        JournalEditorStore.save(activity, editorState);
    }

    public void refreshUi() {
        titleView.setText(editorState.formatTitle(activeFilePath));
        String status = editorState.getStatusMessage();
        if (status.isEmpty()) {
            statusView.setText(R.string.journal_editor_status_idle);
        } else {
            statusView.setText(status);
        }
        loadButton.setEnabled(editorState.canLoad());
        saveButton.setEnabled(editorState.canSave());
        editorInput.setEnabled(!editorState.isBusy());
    }

    public void shutdown() {
        editorExecutor.shutdownNow();
    }

    private void onLoadClicked() {
        if (!editorState.canLoad()) {
            return;
        }
        if (editorState.needsReloadConfirmation()) {
            new AlertDialog.Builder(activity)
                    .setTitle(R.string.journal_reload_title)
                    .setMessage(R.string.journal_reload_message)
                    .setPositiveButton(R.string.btn_reload, (dialog, which) -> {
                        if (!isActivityGone()) {
                            loadFromGitHub();
                        }
                    })
                    .setNegativeButton(R.string.btn_cancel, null)
                    .show();
            return;
        }
        loadFromGitHub();
    }

    private void setEditorTextSilently(String text) {
        suppressEditorWatcher = true;
        try {
            editorInput.setText(text);
        } finally {
            suppressEditorWatcher = false;
        }
    }

    private boolean isActivityGone() {
        return activity.isFinishing() || activity.isDestroyed();
    }
}
