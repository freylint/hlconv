package com.hlconv.alarm;

import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpHandler;
import com.sun.net.httpserver.HttpServer;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.Base64;
import java.util.concurrent.atomic.AtomicInteger;

/** Pure Java unit tests for reading and writing journal.qmd via the GitHub API. */
public final class JournalEditorTest {
    private static int passed = 0;

    public static void main(String[] args) throws Exception {
        testWriteUrlsAndTargetKey();
        testJsonHelpersAndUpdatePayload();
        testFetchJournalDocumentSuccess();
        testFetchJournalDocumentLargeFileFallback();
        testFetchJournalDocumentErrors();
        testUpdateJournalSuccessAndOrderIndependence();
        testUpdateJournalCreated201();
        testUpdateJournalMissingTokenFailsFast();
        testUpdateJournalErrorStatuses();
        testLoadEditSaveRoundTrip();
        testEditorStateLifecycle();
        System.out.println("PASS: " + passed + " of " + passed + " tests passed");
    }

    private static void assertTrue(boolean cond, String name) {
        if (!cond) {
            throw new AssertionError(name + ": expected true");
        }
        passed++;
    }

    private static void assertFalse(boolean cond, String name) {
        if (cond) {
            throw new AssertionError(name + ": expected false");
        }
        passed++;
    }

    private static void assertEquals(long expected, long actual, String name) {
        if (expected != actual) {
            throw new AssertionError(name + ": expected " + expected + ", got " + actual);
        }
        passed++;
    }

    private static void assertEquals(String expected, String actual, String name) {
        if (expected == null ? actual != null : !expected.equals(actual)) {
            throw new AssertionError(name + ": expected '" + expected + "', got '" + actual + "'");
        }
        passed++;
    }

    private static void testWriteUrlsAndTargetKey() {
        JournalSyncConfig defaults = JournalSyncConfig.defaults();
        assertEquals(
                "https://api.github.com/repos/freylint/journal/contents/journal.qmd",
                defaults.buildContentsWriteUrl(),
                "testWriteUrl_defaults");

        JournalSyncConfig nested = new JournalSyncConfig(
                "https://api.github.com/",
                "my org",
                "my-repo",
                "feature/one",
                "/notes/my journal.qmd",
                "tok-1");
        assertEquals(
                "https://api.github.com/repos/my%20org/my-repo/contents/notes/my%20journal.qmd",
                nested.buildContentsWriteUrl(),
                "testWriteUrl_nested");
        assertEquals(
                "https://api.github.com/repos/my%20org/my-repo/contents/notes/my%20journal.qmd?ref=feature%2Fone",
                nested.buildContentsUrl(),
                "testReadUrl_nested");

        JournalSyncConfig sameTargetNewToken = new JournalSyncConfig(
                "https://api.github.com/",
                "my org",
                "my-repo",
                "feature/one",
                "/notes/my journal.qmd",
                "tok-2");
        assertEquals(nested.targetKey(), sameTargetNewToken.targetKey(), "testTargetKey_ignoresToken");

        JournalSyncConfig diffBranch = new JournalSyncConfig(
                "https://api.github.com/",
                "my org",
                "my-repo",
                "main",
                "/notes/my journal.qmd",
                "tok-1");
        assertFalse(nested.targetKey().equals(diffBranch.targetKey()), "testTargetKey_branchDiffers");
    }

    private static void testJsonHelpersAndUpdatePayload() {
        String raw = "Line 1 \"quote\" \\ slash\nLine 2\t\u0007bell";
        String quoted = GitHubJournalClient.quoteJsonString(raw);
        assertEquals(
                "\"Line 1 \\\"quote\\\" \\\\ slash\\nLine 2\\t\\u0007bell\"",
                quoted,
                "testQuoteJsonString");

        String nestedJson = "{\"commit\":{\"sha\":\"commit999\"},\"content\":{\"sha\":\"blob123\",\"name\":\"journal.qmd\"}}";
        assertEquals(
                null,
                GitHubJournalClient.extractTopLevelJsonStringField(nestedJson, "sha"),
                "testTopLevel_ignoresNestedSha");
        String commitObj = GitHubJournalClient.extractJsonObjectField(nestedJson, "commit");
        String contentObj = GitHubJournalClient.extractJsonObjectField(nestedJson, "content");
        assertEquals(
                "commit999",
                GitHubJournalClient.extractTopLevelJsonStringField(commitObj, "sha"),
                "testTopLevel_commitSha");
        assertEquals(
                "blob123",
                GitHubJournalClient.extractTopLevelJsonStringField(contentObj, "sha"),
                "testTopLevel_contentSha");

        String payload = GitHubJournalClient.buildUpdatePayload(
                "Save \"journal\"",
                "Hello \u2603\n",
                "main",
                "abc123");
        assertEquals(
                "Save \"journal\"",
                GitHubJournalClient.extractTopLevelJsonStringField(payload, "message"),
                "testPayload_message");
        assertEquals(
                "main",
                GitHubJournalClient.extractTopLevelJsonStringField(payload, "branch"),
                "testPayload_branch");
        assertEquals(
                "abc123",
                GitHubJournalClient.extractTopLevelJsonStringField(payload, "sha"),
                "testPayload_sha");
        String b64 = GitHubJournalClient.extractTopLevelJsonStringField(payload, "content");
        String decoded = new String(Base64.getDecoder().decode(b64), StandardCharsets.UTF_8);
        assertEquals("Hello \u2603\n", decoded, "testPayload_decodedContent");

        String noShaPayload = GitHubJournalClient.buildUpdatePayload("Create", "hi", "main", "");
        assertEquals(
                null,
                GitHubJournalClient.extractTopLevelJsonStringField(noShaPayload, "sha"),
                "testPayload_noSha");
    }

    private static void testFetchJournalDocumentSuccess() throws Exception {
        final String[] seenMethod = new String[1];
        final String[] seenPath = new String[1];
        final String[] seenQuery = new String[1];
        final String[] seenAccept = new String[1];
        final String[] seenAuth = new String[1];
        final String[] seenApiVersion = new String[1];

        String text = "---\ntitle: \"Journal\"\n---\n\n- [AI:O] Test\n";
        String b64 = Base64.getEncoder().encodeToString(text.getBytes(StandardCharsets.UTF_8));
        String json = "{\"name\":\"journal.qmd\",\"sha\":\"sha-doc-1\",\"encoding\":\"base64\",\"content\":\""
                + b64.substring(0, 10) + "\\n" + b64.substring(10) + "\\n\"}";

        HttpServer server = startServer(new HttpHandler() {
            @Override
            public void handle(HttpExchange exchange) throws IOException {
                seenMethod[0] = exchange.getRequestMethod();
                seenPath[0] = exchange.getRequestURI().getPath();
                seenQuery[0] = exchange.getRequestURI().getQuery();
                seenAccept[0] = exchange.getRequestHeaders().getFirst("Accept");
                seenAuth[0] = exchange.getRequestHeaders().getFirst("Authorization");
                seenApiVersion[0] = exchange.getRequestHeaders().getFirst("X-GitHub-Api-Version");

                byte[] body = json.getBytes(StandardCharsets.UTF_8);
                exchange.getResponseHeaders().set("Content-Type", "application/json; charset=utf-8");
                exchange.getResponseHeaders().set("ETag", "\"etag-doc-1\"");
                exchange.sendResponseHeaders(200, body.length);
                try (OutputStream os = exchange.getResponseBody()) {
                    os.write(body);
                }
            }
        });

        try {
            JournalSyncConfig cfg = new JournalSyncConfig(
                    baseUrl(server),
                    "freylint",
                    "journal",
                    "main",
                    "journal.qmd",
                    "tok-read");
            GitHubJournalClient.FileDocument doc = GitHubJournalClient.fetchJournalDocument(cfg);
            assertEquals("GET", seenMethod[0], "testFetchDoc_method");
            assertEquals("/repos/freylint/journal/contents/journal.qmd", seenPath[0], "testFetchDoc_path");
            assertEquals("ref=main", seenQuery[0], "testFetchDoc_query");
            assertEquals("application/vnd.github+json", seenAccept[0], "testFetchDoc_accept");
            assertEquals("Bearer tok-read", seenAuth[0], "testFetchDoc_auth");
            assertEquals("2022-11-28", seenApiVersion[0], "testFetchDoc_apiVersion");
            assertEquals(text, doc.content, "testFetchDoc_content");
            assertEquals("sha-doc-1", doc.sha, "testFetchDoc_sha");
            assertEquals("\"etag-doc-1\"", doc.etag, "testFetchDoc_etag");
        } finally {
            server.stop(0);
        }
    }

    private static void testFetchJournalDocumentLargeFileFallback() throws Exception {
        String largeText = "## Large Journal\n- 07:00 Wake up\n";
        HttpServer server = startServer(new HttpHandler() {
            @Override
            public void handle(HttpExchange exchange) throws IOException {
                String accept = exchange.getRequestHeaders().getFirst("Accept");
                if ("application/vnd.github+json".equals(accept)) {
                    byte[] body = "{\"sha\":\"sha-large-1\",\"encoding\":\"none\",\"content\":\"\"}"
                            .getBytes(StandardCharsets.UTF_8);
                    exchange.getResponseHeaders().set("Content-Type", "application/json");
                    exchange.sendResponseHeaders(200, body.length);
                    try (OutputStream os = exchange.getResponseBody()) {
                        os.write(body);
                    }
                } else {
                    byte[] body = largeText.getBytes(StandardCharsets.UTF_8);
                    exchange.getResponseHeaders().set("Content-Type", "application/vnd.github.raw+json");
                    exchange.sendResponseHeaders(200, body.length);
                    try (OutputStream os = exchange.getResponseBody()) {
                        os.write(body);
                    }
                }
            }
        });

        try {
            JournalSyncConfig cfg = new JournalSyncConfig(
                    baseUrl(server),
                    "freylint",
                    "journal",
                    "main",
                    "journal.qmd",
                    "tok-large");
            GitHubJournalClient.FileDocument doc = GitHubJournalClient.fetchJournalDocument(cfg);
            assertEquals("sha-large-1", doc.sha, "testFetchLarge_sha");
            assertEquals(largeText, doc.content, "testFetchLarge_content");
        } finally {
            server.stop(0);
        }
    }

    private static void testFetchJournalDocumentErrors() throws Exception {
        assertFetchDocError(200, "[{\"name\":\"journal.qmd\"}]", "folder", "testFetchDoc_folder");
        assertFetchDocError(200, "{\"encoding\":\"base64\",\"content\":\"\"}", "SHA", "testFetchDoc_missingSha");
        assertFetchDocError(404, "{\"message\":\"Not Found\"}", "404", "testFetchDoc_404");
    }

    private static void assertFetchDocError(
            int code,
            String responseJson,
            String expectedSnippet,
            String name) throws Exception {
        HttpServer server = startServer(new HttpHandler() {
            @Override
            public void handle(HttpExchange exchange) throws IOException {
                byte[] body = responseJson.getBytes(StandardCharsets.UTF_8);
                exchange.getResponseHeaders().set("Content-Type", "application/json");
                exchange.sendResponseHeaders(code, body.length);
                try (OutputStream os = exchange.getResponseBody()) {
                    os.write(body);
                }
            }
        });

        try {
            JournalSyncConfig cfg = new JournalSyncConfig(
                    baseUrl(server),
                    "freylint",
                    "journal",
                    "main",
                    "journal.qmd",
                    "tok");
            boolean threw = false;
            try {
                GitHubJournalClient.fetchJournalDocument(cfg);
            } catch (GitHubJournalClient.JournalFetchException e) {
                threw = true;
                assertTrue(e.getMessage().contains(expectedSnippet), name + "_msg:" + e.getMessage());
            }
            assertTrue(threw, name + "_threw");
        } finally {
            server.stop(0);
        }
    }

    private static void testUpdateJournalSuccessAndOrderIndependence() throws Exception {
        final String[] seenMethod = new String[1];
        final String[] seenPath = new String[1];
        final String[] seenQuery = new String[1];
        final String[] seenAuth = new String[1];
        final String[] seenContentType = new String[1];
        final String[] seenBody = new String[1];

        HttpServer server = startServer(new HttpHandler() {
            @Override
            public void handle(HttpExchange exchange) throws IOException {
                seenMethod[0] = exchange.getRequestMethod();
                seenPath[0] = exchange.getRequestURI().getPath();
                seenQuery[0] = exchange.getRequestURI().getQuery();
                seenAuth[0] = exchange.getRequestHeaders().getFirst("Authorization");
                seenContentType[0] = exchange.getRequestHeaders().getFirst("Content-Type");
                seenBody[0] = readAll(exchange.getRequestBody());

                // Put "commit" before "content" so order-independent parsing is verified.
                String resp = "{\"commit\":{\"sha\":\"commit1234567890\"},"
                        + "\"content\":{\"name\":\"journal.qmd\",\"sha\":\"new-blob-sha-2\"}}";
                byte[] bytes = resp.getBytes(StandardCharsets.UTF_8);
                exchange.getResponseHeaders().set("Content-Type", "application/json");
                exchange.sendResponseHeaders(200, bytes.length);
                try (OutputStream os = exchange.getResponseBody()) {
                    os.write(bytes);
                }
            }
        });

        try {
            JournalSyncConfig cfg = new JournalSyncConfig(
                    baseUrl(server),
                    "freylint",
                    "journal",
                    "main",
                    "journal.qmd",
                    "tok-write");
            String updatedText = "# Journal\nUpdated \u2713\n";
            GitHubJournalClient.SaveResult res = GitHubJournalClient.updateJournal(
                    cfg,
                    updatedText,
                    "old-blob-sha-1",
                    "");

            assertEquals("PUT", seenMethod[0], "testUpdate_method");
            assertEquals("/repos/freylint/journal/contents/journal.qmd", seenPath[0], "testUpdate_path");
            assertEquals(null, seenQuery[0], "testUpdate_noRefQuery");
            assertEquals("Bearer tok-write", seenAuth[0], "testUpdate_auth");
            assertTrue(seenContentType[0].contains("application/json"), "testUpdate_contentType");

            assertEquals(
                    "Update journal.qmd from Minimal Alarm",
                    GitHubJournalClient.extractTopLevelJsonStringField(seenBody[0], "message"),
                    "testUpdate_defaultMessage");
            assertEquals(
                    "main",
                    GitHubJournalClient.extractTopLevelJsonStringField(seenBody[0], "branch"),
                    "testUpdate_branch");
            assertEquals(
                    "old-blob-sha-1",
                    GitHubJournalClient.extractTopLevelJsonStringField(seenBody[0], "sha"),
                    "testUpdate_sha");
            String encoded = GitHubJournalClient.extractTopLevelJsonStringField(seenBody[0], "content");
            String decoded = new String(Base64.getDecoder().decode(encoded), StandardCharsets.UTF_8);
            assertEquals(updatedText, decoded, "testUpdate_decodedBody");

            assertEquals("new-blob-sha-2", res.sha, "testUpdate_newSha");
            assertEquals("commit1234567890", res.commitSha, "testUpdate_commitSha");
            assertEquals("commit1", res.shortCommitSha(), "testUpdate_shortCommitSha");
            assertEquals(updatedText, res.content, "testUpdate_savedContent");
        } finally {
            server.stop(0);
        }
    }

    private static void testUpdateJournalCreated201() throws Exception {
        HttpServer server = startServer(new HttpHandler() {
            @Override
            public void handle(HttpExchange exchange) throws IOException {
                String resp = "{\"content\":{\"sha\":\"created-sha\"},\"commit\":{\"sha\":\"abc987654\"}}";
                byte[] bytes = resp.getBytes(StandardCharsets.UTF_8);
                exchange.getResponseHeaders().set("Content-Type", "application/json");
                exchange.sendResponseHeaders(201, bytes.length);
                try (OutputStream os = exchange.getResponseBody()) {
                    os.write(bytes);
                }
            }
        });

        try {
            JournalSyncConfig cfg = new JournalSyncConfig(
                    baseUrl(server),
                    "freylint",
                    "journal",
                    "main",
                    "journal.qmd",
                    "tok-create");
            GitHubJournalClient.SaveResult res = GitHubJournalClient.updateJournal(
                    cfg,
                    "New journal\n",
                    "",
                    "Create journal.qmd");
            assertEquals("created-sha", res.sha, "testUpdate201_sha");
            assertEquals("abc9876", res.shortCommitSha(), "testUpdate201_shortCommit");
        } finally {
            server.stop(0);
        }
    }

    private static void testUpdateJournalMissingTokenFailsFast() throws Exception {
        AtomicInteger hits = new AtomicInteger(0);
        HttpServer server = startServer(new HttpHandler() {
            @Override
            public void handle(HttpExchange exchange) throws IOException {
                hits.incrementAndGet();
                exchange.sendResponseHeaders(200, -1);
            }
        });

        try {
            JournalSyncConfig cfg = new JournalSyncConfig(
                    baseUrl(server),
                    "freylint",
                    "journal",
                    "main",
                    "journal.qmd",
                    "");
            boolean threw = false;
            try {
                GitHubJournalClient.updateJournal(cfg, "hello", "sha1", "msg");
            } catch (GitHubJournalClient.JournalFetchException e) {
                threw = true;
                assertEquals(401, e.statusCode, "testNoToken_status");
                assertTrue(e.getMessage().contains("GitHub token"), "testNoToken_msg");
            }
            assertTrue(threw, "testNoToken_threw");
            assertEquals(0, hits.get(), "testNoToken_noNetworkCall");
        } finally {
            server.stop(0);
        }
    }

    private static void testUpdateJournalErrorStatuses() throws Exception {
        assertWriteError(401, "Bad credentials", null, "401", "testWriteErr_401");
        assertWriteError(403, "API rate limit exceeded", "0", "rate limit", "testWriteErr_403Rate");
        assertWriteError(403, "Resource not accessible", "10", "Contents write permission", "testWriteErr_403Perm");
        assertWriteError(404, "Not Found", null, "404", "testWriteErr_404");
        assertWriteError(409, "journal.qmd does not match", null, "409", "testWriteErr_409");
        assertWriteError(422, "Invalid request", null, "422", "testWriteErr_422");
    }

    private static void assertWriteError(
            int statusCode,
            String apiMessage,
            String rateRemaining,
            String expectedSnippet,
            String name) throws Exception {
        HttpServer server = startServer(new HttpHandler() {
            @Override
            public void handle(HttpExchange exchange) throws IOException {
                readAll(exchange.getRequestBody());
                byte[] body = ("{\"message\":\"" + apiMessage + "\"}").getBytes(StandardCharsets.UTF_8);
                exchange.getResponseHeaders().set("Content-Type", "application/json");
                if (rateRemaining != null) {
                    exchange.getResponseHeaders().set("X-RateLimit-Remaining", rateRemaining);
                }
                exchange.sendResponseHeaders(statusCode, body.length);
                try (OutputStream os = exchange.getResponseBody()) {
                    os.write(body);
                }
            }
        });

        try {
            JournalSyncConfig cfg = new JournalSyncConfig(
                    baseUrl(server),
                    "freylint",
                    "journal",
                    "main",
                    "journal.qmd",
                    "tok");
            boolean threw = false;
            try {
                GitHubJournalClient.updateJournal(cfg, "text", "sha1", "msg");
            } catch (GitHubJournalClient.JournalFetchException e) {
                threw = true;
                assertEquals(statusCode, e.statusCode, name + "_status");
                assertTrue(
                        e.getMessage().contains(expectedSnippet),
                        name + "_msg:" + e.getMessage());
            }
            assertTrue(threw, name + "_threw");
        } finally {
            server.stop(0);
        }
    }

    private static void testLoadEditSaveRoundTrip() throws Exception {
        final String[] currentText = {"# Start\n- line 1\n"};
        final String[] currentSha = {"sha-v1"};
        final int[] saveCount = {0};

        HttpServer server = startServer(new HttpHandler() {
            @Override
            public void handle(HttpExchange exchange) throws IOException {
                if ("GET".equals(exchange.getRequestMethod())) {
                    String b64 = Base64.getEncoder().encodeToString(
                            currentText[0].getBytes(StandardCharsets.UTF_8));
                    String json = "{\"sha\":\"" + currentSha[0]
                            + "\",\"encoding\":\"base64\",\"content\":\"" + b64 + "\"}";
                    byte[] bytes = json.getBytes(StandardCharsets.UTF_8);
                    exchange.getResponseHeaders().set("Content-Type", "application/json");
                    exchange.sendResponseHeaders(200, bytes.length);
                    try (OutputStream os = exchange.getResponseBody()) {
                        os.write(bytes);
                    }
                    return;
                }
                if ("PUT".equals(exchange.getRequestMethod())) {
                    String reqBody = readAll(exchange.getRequestBody());
                    String sentSha = GitHubJournalClient.extractTopLevelJsonStringField(reqBody, "sha");
                    if (!currentSha[0].equals(sentSha)) {
                        byte[] err = "{\"message\":\"SHA mismatch\"}".getBytes(StandardCharsets.UTF_8);
                        exchange.sendResponseHeaders(409, err.length);
                        try (OutputStream os = exchange.getResponseBody()) {
                            os.write(err);
                        }
                        return;
                    }
                    saveCount[0]++;
                    String encoded = GitHubJournalClient.extractTopLevelJsonStringField(reqBody, "content");
                    currentText[0] = new String(
                            Base64.getDecoder().decode(encoded),
                            StandardCharsets.UTF_8);
                    currentSha[0] = "sha-v" + (saveCount[0] + 1);
                    String resp = "{\"content\":{\"sha\":\"" + currentSha[0]
                            + "\"},\"commit\":{\"sha\":\"c00000" + saveCount[0] + "99\"}}";
                    byte[] bytes = resp.getBytes(StandardCharsets.UTF_8);
                    exchange.getResponseHeaders().set("Content-Type", "application/json");
                    exchange.sendResponseHeaders(200, bytes.length);
                    try (OutputStream os = exchange.getResponseBody()) {
                        os.write(bytes);
                    }
                }
            }
        });

        try {
            JournalSyncConfig cfg = new JournalSyncConfig(
                    baseUrl(server),
                    "freylint",
                    "journal",
                    "main",
                    "journal.qmd",
                    "tok-rt");
            GitHubJournalClient.FileDocument loaded = GitHubJournalClient.fetchJournalDocument(cfg);
            assertEquals("sha-v1", loaded.sha, "testRT_loadSha");

            String edit1 = loaded.content + "- line 2\n";
            GitHubJournalClient.SaveResult save1 =
                    GitHubJournalClient.updateJournal(cfg, edit1, loaded.sha, null);
            assertEquals("sha-v2", save1.sha, "testRT_save1Sha");

            String edit2 = save1.content + "- line 3\n";
            GitHubJournalClient.SaveResult save2 =
                    GitHubJournalClient.updateJournal(cfg, edit2, save1.sha, null);
            assertEquals("sha-v3", save2.sha, "testRT_save2Sha");
            assertEquals(edit2, currentText[0], "testRT_serverText");
        } finally {
            server.stop(0);
        }
    }

    private static void testEditorStateLifecycle() {
        JournalEditorState state = new JournalEditorState();
        assertFalse(state.isLoaded(), "testState_initLoaded");
        assertFalse(state.isDirty(), "testState_initDirty");
        assertTrue(state.canLoad(), "testState_initCanLoad");
        assertFalse(state.canSave(), "testState_initCanSave");
        assertEquals("journal.qmd", state.formatTitle("journal.qmd"), "testState_initTitle");

        assertEquals(0, JournalEditorState.countLines(""), "testCountLines_empty");
        assertEquals(1, JournalEditorState.countLines("one"), "testCountLines_oneNoNewline");
        assertEquals(1, JournalEditorState.countLines("one\n"), "testCountLines_oneNewline");
        assertEquals(2, JournalEditorState.countLines("one\ntwo"), "testCountLines_two");

        state.onLoadStarted();
        assertTrue(state.isBusy(), "testState_loadingBusy");
        assertFalse(state.canLoad(), "testState_loadingCanLoad");
        assertFalse(state.canSave(), "testState_loadingCanSave");

        state.onLoadSucceeded("k1", "line1\nline2\n", "sha1");
        assertTrue(state.isLoaded(), "testState_loaded");
        assertFalse(state.isBusy(), "testState_loadedNotBusy");
        assertFalse(state.isDirty(), "testState_loadedClean");
        assertFalse(state.canSave(), "testState_loadedCannotSaveClean");
        assertEquals("Loaded (2 lines)", state.getStatusMessage(), "testState_loadedStatus");

        state.onTextChanged("line1\nline2\nline3\n");
        assertTrue(state.isDirty(), "testState_dirtyAfterEdit");
        assertTrue(state.canSave(), "testState_canSaveWhenDirty");
        assertTrue(state.needsReloadConfirmation(), "testState_needsReloadConfirm");
        assertEquals("journal.qmd *", state.formatTitle("notes/journal.qmd"), "testState_dirtyTitle");
        assertEquals("Unsaved changes", state.getStatusMessage(), "testState_dirtyStatus");

        // Reverting text back to baseline clears dirty flag.
        state.onTextChanged("line1\nline2\n");
        assertFalse(state.isDirty(), "testState_cleanAfterRevert");
        assertFalse(state.canSave(), "testState_cannotSaveAfterRevert");

        // Load failure preserves current draft and sha.
        state.onTextChanged("draft text");
        state.onLoadStarted();
        state.onLoadFailed("Network error");
        assertFalse(state.isBusy(), "testState_loadFailNotBusy");
        assertEquals("draft text", state.getCurrentContent(), "testState_loadFailKeepsDraft");
        assertEquals("sha1", state.getSha(), "testState_loadFailKeepsSha");
        assertEquals("Network error", state.getStatusMessage(), "testState_loadFailMsg");

        // Save failure preserves unsaved edits and sha.
        state.onSaveStarted();
        state.onSaveFailed("Saving requires a GitHub token");
        assertTrue(state.isDirty(), "testState_saveFailKeepsDirty");
        assertEquals("draft text", state.getCurrentContent(), "testState_saveFailKeepsDraft");
        assertEquals("sha1", state.getSha(), "testState_saveFailKeepsSha");

        // Save success updates sha and baseline.
        state.onSaveSucceeded("draft text", "sha2", "abcdef123456");
        assertFalse(state.isDirty(), "testState_saveSuccessClean");
        assertEquals("sha2", state.getSha(), "testState_saveSuccessSha");
        assertEquals("Saved (abcdef1)", state.getStatusMessage(), "testState_saveSuccessMsg");

        // Same target keeps loaded state; different target resets it.
        assertFalse(state.onTargetChanged("k1"), "testState_sameTargetNoReset");
        assertTrue(state.isLoaded(), "testState_sameTargetStaysLoaded");
        assertTrue(state.onTargetChanged("k2"), "testState_diffTargetResets");
        assertFalse(state.isLoaded(), "testState_diffTargetNotLoaded");
        assertEquals("", state.getCurrentContent(), "testState_diffTargetClearedText");
    }

    private static String readAll(InputStream in) throws IOException {
        if (in == null) {
            return "";
        }
        try (InputStream stream = in; ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            byte[] buf = new byte[4096];
            int n;
            while ((n = stream.read(buf)) != -1) {
                out.write(buf, 0, n);
            }
            return new String(out.toByteArray(), StandardCharsets.UTF_8);
        }
    }

    private static HttpServer startServer(HttpHandler handler) throws IOException {
        HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        server.createContext("/", handler);
        server.start();
        return server;
    }

    private static String baseUrl(HttpServer server) {
        return "http://127.0.0.1:" + server.getAddress().getPort();
    }
}
