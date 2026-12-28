package com.hlconv.alarm;

/** Holds the loaded text, draft edits, and save state for the journal editor. */
public final class JournalEditorState {
    private boolean loaded;
    private boolean busy;
    private String sha;
    private String loadedContent;
    private String currentContent;
    private String targetKey;
    private String statusMessage;

    public JournalEditorState() {
        this.loaded = false;
        this.busy = false;
        this.sha = "";
        this.loadedContent = "";
        this.currentContent = "";
        this.targetKey = "";
        this.statusMessage = "";
    }

    /** Restore saved editor state from disk. */
    public static JournalEditorState restore(
            boolean loaded,
            String targetKey,
            String sha,
            String loadedContent,
            String currentContent,
            String statusMessage) {
        JournalEditorState state = new JournalEditorState();
        state.loaded = loaded;
        state.targetKey = nonNull(targetKey);
        state.sha = nonNull(sha);
        state.loadedContent = nonNull(loadedContent);
        state.currentContent = nonNull(currentContent);
        state.statusMessage = nonNull(statusMessage);
        return state;
    }

    public boolean isLoaded() {
        return loaded;
    }

    public boolean isBusy() {
        return busy;
    }

    public String getSha() {
        return sha;
    }

    public String getLoadedContent() {
        return loadedContent;
    }

    public String getCurrentContent() {
        return currentContent;
    }

    public String getTargetKey() {
        return targetKey;
    }

    public String getStatusMessage() {
        return statusMessage;
    }

    public boolean isDirty() {
        return loaded && !currentContent.equals(loadedContent);
    }

    public boolean canLoad() {
        return !busy;
    }

    public boolean canSave() {
        return loaded && !busy && isDirty();
    }

    public boolean needsReloadConfirmation() {
        return isDirty();
    }

    /** Count lines in text using standard newline rules. */
    public static int countLines(String text) {
        if (text == null || text.isEmpty()) {
            return 0;
        }
        int lines = 0;
        for (int i = 0; i < text.length(); i++) {
            if (text.charAt(i) == '\n') {
                lines++;
            }
        }
        if (text.charAt(text.length() - 1) != '\n') {
            lines++;
        }
        return lines;
    }

    /** Build the editor title from the file name and dirty state. */
    public String formatTitle(String filePath) {
        String name = fileName(filePath);
        return isDirty() ? (name + " *") : name;
    }

    public void onLoadStarted() {
        busy = true;
        statusMessage = "Loading journal from GitHub\u2026";
    }

    public void onLoadSucceeded(String targetKey, String content, String sha) {
        busy = false;
        loaded = true;
        this.targetKey = nonNull(targetKey);
        this.sha = nonNull(sha);
        this.loadedContent = nonNull(content);
        this.currentContent = this.loadedContent;
        this.statusMessage = loadedLineStatus(this.loadedContent);
    }

    public void onLoadFailed(String error) {
        busy = false;
        statusMessage = nonNull(error);
    }

    public void onTextChanged(String nextText) {
        currentContent = nonNull(nextText);
        if (!loaded) {
            return;
        }
        if (isDirty()) {
            statusMessage = "Unsaved changes";
        } else {
            statusMessage = loadedLineStatus(loadedContent);
        }
    }

    public void onSaveStarted() {
        busy = true;
        statusMessage = "Saving to GitHub\u2026";
    }

    public void onSaveSucceeded(String savedContent, String newSha, String commitSha) {
        busy = false;
        loaded = true;
        sha = nonNull(newSha);
        loadedContent = nonNull(savedContent);
        currentContent = loadedContent;
        String shortCommit = nonNull(commitSha);
        if (shortCommit.length() > 7) {
            shortCommit = shortCommit.substring(0, 7);
        }
        statusMessage = shortCommit.isEmpty() ? "Saved" : ("Saved (" + shortCommit + ")");
    }

    public void onSaveFailed(String error) {
        busy = false;
        statusMessage = nonNull(error);
    }

    /** Reset loaded state when the configured GitHub file target changes. */
    public boolean onTargetChanged(String nextTargetKey) {
        String next = nonNull(nextTargetKey);
        if (!targetKey.isEmpty() && !targetKey.equals(next)) {
            loaded = false;
            sha = "";
            loadedContent = "";
            currentContent = "";
            statusMessage = "";
            targetKey = next;
            return true;
        }
        if (targetKey.isEmpty() && !next.isEmpty()) {
            targetKey = next;
        }
        return false;
    }

    private static String loadedLineStatus(String content) {
        int lines = countLines(content);
        return "Loaded (" + lines + (lines == 1 ? " line)" : " lines)");
    }

    private static String fileName(String filePath) {
        if (filePath == null || filePath.trim().isEmpty()) {
            return JournalSyncConfig.DEFAULT_PATH;
        }
        String trimmed = filePath.trim();
        int slash = trimmed.lastIndexOf('/');
        if (slash >= 0 && slash + 1 < trimmed.length()) {
            return trimmed.substring(slash + 1);
        }
        return trimmed;
    }

    private static String nonNull(String value) {
        return value == null ? "" : value;
    }
}
