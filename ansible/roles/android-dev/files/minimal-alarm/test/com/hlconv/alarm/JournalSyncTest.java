package com.hlconv.alarm;

import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpHandler;
import com.sun.net.httpserver.HttpServer;
import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Base64;
import java.util.Collections;
import java.util.List;
import java.util.TimeZone;

/** Pure Java unit tests for GitHub sync config, client, and reconciler. */
public final class JournalSyncTest {
    private static int passed = 0;

    public static void main(String[] args) throws Exception {
        testConfigUrlBuilding();
        testDecodeContentRawAndBase64();
        testClientRawRequestAndHeaders();
        testClientBase64JsonResponse();
        testClientErrorStatuses();
        testReconcilePreservesLocalAndUpdatesJournal();
        testEndToEndSyncFromLocalServer();
        System.out.println("PASS: " + passed + " of " + passed + " tests passed");
    }

    private static void assertTrue(boolean cond, String name) {
        if (!cond) {
            throw new AssertionError(name + ": expected true");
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
        if (!expected.equals(actual)) {
            throw new AssertionError(name + ": expected '" + expected + "', got '" + actual + "'");
        }
        passed++;
    }

    private static void testConfigUrlBuilding() {
        JournalSyncConfig defaults = JournalSyncConfig.defaults();
        assertEquals(
                "https://api.github.com/repos/freylint/journal/contents/journal.qmd?ref=main",
                defaults.buildContentsUrl(),
                "testConfig_defaultUrl");

        JournalSyncConfig nested = new JournalSyncConfig(
                "https://api.github.com/",
                "my org",
                "my-repo",
                "feature/one",
                "/notes/my journal.qmd",
                "tok");
        assertEquals(
                "https://api.github.com/repos/my%20org/my-repo/contents/notes/my%20journal.qmd?ref=feature%2Fone",
                nested.buildContentsUrl(),
                "testConfig_nestedUrl");
        assertTrue(nested.hasToken(), "testConfig_hasToken");
    }

    private static void testDecodeContentRawAndBase64() throws Exception {
        String raw = "## Alarms\n- 07:00 Wake up\n";
        assertEquals(
                raw,
                GitHubJournalClient.decodeContent(raw, "application/vnd.github.raw+json; charset=utf-8"),
                "testDecode_raw");

        String encoded = Base64.getEncoder().encodeToString(raw.getBytes(StandardCharsets.UTF_8));
        String json = "{\"name\":\"journal.qmd\",\"encoding\":\"base64\",\"content\":\""
                + encoded.substring(0, 8) + "\\n" + encoded.substring(8) + "\\n\"}";
        assertEquals(
                raw,
                GitHubJournalClient.decodeContent(json, "application/json; charset=utf-8"),
                "testDecode_base64Json");
    }

    private static void testClientRawRequestAndHeaders() throws Exception {
        final String[] seenPath = new String[1];
        final String[] seenQuery = new String[1];
        final String[] seenAccept = new String[1];
        final String[] seenAuth = new String[1];
        final String[] seenApiVersion = new String[1];
        final String[] seenUserAgent = new String[1];

        HttpServer server = startServer(new HttpHandler() {
            @Override
            public void handle(HttpExchange exchange) throws IOException {
                seenPath[0] = exchange.getRequestURI().getPath();
                seenQuery[0] = exchange.getRequestURI().getQuery();
                seenAccept[0] = exchange.getRequestHeaders().getFirst("Accept");
                seenAuth[0] = exchange.getRequestHeaders().getFirst("Authorization");
                seenApiVersion[0] = exchange.getRequestHeaders().getFirst("X-GitHub-Api-Version");
                seenUserAgent[0] = exchange.getRequestHeaders().getFirst("User-Agent");

                byte[] body = "## Alarms\n- 07:30 Tea\n".getBytes(StandardCharsets.UTF_8);
                exchange.getResponseHeaders().set("Content-Type", "application/vnd.github.raw+json");
                exchange.getResponseHeaders().set("ETag", "\"etag-1\"");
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
                    "secret-token");
            GitHubJournalClient.FetchResult res = GitHubJournalClient.fetchJournal(cfg);

            assertEquals("/repos/freylint/journal/contents/journal.qmd", seenPath[0], "testRaw_path");
            assertEquals("ref=main", seenQuery[0], "testRaw_query");
            assertEquals("application/vnd.github.raw+json", seenAccept[0], "testRaw_accept");
            assertEquals("Bearer secret-token", seenAuth[0], "testRaw_auth");
            assertEquals("2022-11-28", seenApiVersion[0], "testRaw_apiVersion");
            assertEquals("hlconv-minimal-alarm", seenUserAgent[0], "testRaw_userAgent");
            assertEquals("## Alarms\n- 07:30 Tea\n", res.content, "testRaw_content");
            assertEquals("\"etag-1\"", res.etag, "testRaw_etag");
        } finally {
            server.stop(0);
        }
    }

    private static void testClientBase64JsonResponse() throws Exception {
        String md = "## Alarms\n- 06:15 Run\n";
        String b64 = Base64.getEncoder().encodeToString(md.getBytes(StandardCharsets.UTF_8));
        String json = "{\"encoding\":\"base64\",\"content\":\"" + b64 + "\"}";

        HttpServer server = startServer(new HttpHandler() {
            @Override
            public void handle(HttpExchange exchange) throws IOException {
                byte[] body = json.getBytes(StandardCharsets.UTF_8);
                exchange.getResponseHeaders().set("Content-Type", "application/json; charset=utf-8");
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
                    "");
            GitHubJournalClient.FetchResult res = GitHubJournalClient.fetchJournal(cfg);
            assertEquals(md, res.content, "testJson_decodedContent");
        } finally {
            server.stop(0);
        }
    }

    private static void testClientErrorStatuses() throws Exception {
        assertFetchError(401, "Bad credentials", null, "tok", "401", "testErr_401");
        assertFetchError(403, "API rate limit exceeded", "0", "", "rate limit", "testErr_403Rate");
        assertFetchError(403, "Forbidden", "10", "tok", "403", "testErr_403Forbidden");
        assertFetchError(404, "Not Found", null, "", "Private repos need a GitHub token", "testErr_404NoTok");
        assertFetchError(404, "Not Found", null, "tok", "404", "testErr_404WithTok");
    }

    private static void assertFetchError(
            int statusCode,
            String apiMessage,
            String rateRemaining,
            String token,
            String expectedSnippet,
            String name) throws Exception {
        HttpServer server = startServer(new HttpHandler() {
            @Override
            public void handle(HttpExchange exchange) throws IOException {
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
                    token);
            boolean threw = false;
            try {
                GitHubJournalClient.fetchJournal(cfg);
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

    private static void testReconcilePreservesLocalAndUpdatesJournal() {
        TimeZone utc = TimeZone.getTimeZone("UTC");
        long now = 1770000000000L;

        List<AlarmItem> existing = Arrays.asList(
                new AlarmItem(1, 6, 0, true, 1234L, "Local Alarm"),
                new AlarmItem(2, 7, 0, true, 2345L, "Wake up", "journal:07:00:wake up"),
                new AlarmItem(3, 9, 0, true, 3456L, "Old Journal", "journal:09:00:old journal"));

        List<JournalAlarmParser.ParsedAlarm> parsed = Arrays.asList(
                new JournalAlarmParser.ParsedAlarm(7, 0, false, "Wake up"),
                new JournalAlarmParser.ParsedAlarm(8, 30, true, "Coffee"));

        JournalAlarmReconciler.ReconcileResult res = JournalAlarmReconciler.reconcile(
                existing,
                parsed,
                4,
                now,
                utc);

        assertEquals(3, res.mergedAlarms.size(), "testReconcile_size");
        assertEquals(1, res.addedCount, "testReconcile_added");
        assertEquals(1, res.updatedCount, "testReconcile_updated");
        assertEquals(1, res.removedCount, "testReconcile_removed");
        assertEquals(2, res.totalJournalCount, "testReconcile_total");
        assertEquals(5, res.nextId, "testReconcile_nextId");

        // Local alarm stays untouched.
        AlarmItem local = AlarmList.findById(res.mergedAlarms, 1);
        assertTrue(local != null && !local.isFromJournal(), "testReconcile_localKept");
        assertEquals(1234L, local.triggerAtMillis, "testReconcile_localTriggerKept");

        // Disabled journal alarm keeps id=2 and is canceled.
        AlarmItem disabledJournal = AlarmList.findById(res.mergedAlarms, 2);
        assertTrue(disabledJournal != null && !disabledJournal.enabled, "testReconcile_journalDisabled");
        assertTrue(res.canceledAlarmIds.contains(2), "testReconcile_canceled2");

        // Removed journal alarm id=3 is canceled.
        assertTrue(AlarmList.findById(res.mergedAlarms, 3) == null, "testReconcile_removed3");
        assertTrue(res.canceledAlarmIds.contains(3), "testReconcile_canceled3");

        // New journal alarm gets id=4 and is scheduled.
        AlarmItem addedJournal = AlarmList.findById(res.mergedAlarms, 4);
        assertTrue(addedJournal != null && addedJournal.isFromJournal(), "testReconcile_added4");
        assertTrue(addedJournal.enabled, "testReconcile_added4Enabled");
        assertEquals(1, res.alarmsToSchedule.size(), "testReconcile_scheduleCount");
        assertEquals(4, res.alarmsToSchedule.get(0).id, "testReconcile_scheduleId");
    }

    private static void testEndToEndSyncFromLocalServer() throws Exception {
        String md = ""
                + "## Alarms\n"
                + "- 06:45 Gym\n"
                + "- [x] 08:00 Skipped\n";
        HttpServer server = startServer(new HttpHandler() {
            @Override
            public void handle(HttpExchange exchange) throws IOException {
                byte[] body = md.getBytes(StandardCharsets.UTF_8);
                exchange.getResponseHeaders().set("Content-Type", "application/vnd.github.raw+json");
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
                    "");
            GitHubJournalClient.FetchResult fetch = GitHubJournalClient.fetchJournal(cfg);
            List<JournalAlarmParser.ParsedAlarm> parsed = JournalAlarmParser.parse(fetch.content);
            JournalAlarmReconciler.ReconcileResult res = JournalAlarmReconciler.reconcile(
                    Collections.<AlarmItem>emptyList(),
                    parsed,
                    1,
                    1770000000000L,
                    TimeZone.getTimeZone("UTC"));

            assertEquals(2, res.mergedAlarms.size(), "testE2E_count");
            assertEquals(1, res.alarmsToSchedule.size(), "testE2E_scheduledCount");
            assertEquals("Gym", res.alarmsToSchedule.get(0).label, "testE2E_scheduledLabel");
        } finally {
            server.stop(0);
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
