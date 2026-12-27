package com.hlconv.alarm;

import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpHandler;
import com.sun.net.httpserver.HttpServer;
import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;

/** Pure Java unit tests for mobile reminders parsing, reconciliation, state, and GitHub fetch. */
public final class JournalReminderTest {
    private static int passed = 0;

    public static void main(String[] args) throws Exception {
        testConfigRemindersUrl();
        testParserFormatsAndExclusions();
        testReconcileAndDeliveredCap();
        testStateSerializationAndNotificationId();
        testEndToEndRemindersFetchWithEtag();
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
            throw new AssertionError(name + ": expected '" + expected + "', got '" + actual);
        }
        passed++;
    }

    private static void testConfigRemindersUrl() {
        JournalSyncConfig defaults = JournalSyncConfig.defaults();
        assertEquals(
                "https://api.github.com/repos/freylint/journal/contents/reminders.md?ref=main",
                defaults.buildRemindersContentsUrl(),
                "testConfig_defaultRemindersUrl");

        JournalSyncConfig custom = new JournalSyncConfig(
                "https://api.github.com/",
                "freylint",
                "journal",
                "main",
                "journal.qmd",
                "/notes/mobile reminders.md",
                "tok");
        assertEquals(
                "https://api.github.com/repos/freylint/journal/contents/notes/mobile%20reminders.md?ref=main",
                custom.buildRemindersContentsUrl(),
                "testConfig_customRemindersUrl");
    }

    private static void testParserFormatsAndExclusions() {
        String md = ""
                + "# Reminders\n"
                + "\n"
                + "## Active\n"
                + "\n"
                + "- [ ] 2026-12-27T18:00:00Z | Schedule appointments\n"
                + "- [ ] 2026-12-27 19:30 - Take meds\n"
                + "- [ ] 2026-12-28 Buy milk\n"
                + "* Reminder: Call dentist\n"
                + "- [x] 2026-12-27T10:00:00Z | Already done\n"
                + "- [ ] 2026-12-27T18:00:00Z | Schedule   appointments\n"
                + "\n"
                + "```markdown\n"
                + "- [ ] 2026-12-27T20:00:00Z | Inside code fence\n"
                + "```\n"
                + "\n"
                + "## Completed\n"
                + "- [ ] 2026-12-26T09:00:00Z | Old item in completed\n"
                + "\n"
                + "## Later\n"
                + "- [ ]   \n"
                + "- [ ] Pack charger\n";

        List<JournalReminderParser.ParsedReminder> parsed = JournalReminderParser.parse(md);
        assertEquals(6, parsed.size(), "testParser_count");

        assertEquals("2026-12-27T18:00:00Z", parsed.get(0).timestamp, "testParser_0_ts");
        assertEquals("Schedule appointments", parsed.get(0).message, "testParser_0_msg");
        assertTrue(parsed.get(0).active, "testParser_0_active");

        assertEquals("2026-12-27 19:30", parsed.get(1).timestamp, "testParser_1_ts");
        assertEquals("Take meds", parsed.get(1).message, "testParser_1_msg");

        assertEquals("2026-12-28", parsed.get(2).timestamp, "testParser_2_ts");
        assertEquals("Buy milk", parsed.get(2).message, "testParser_2_msg");

        assertEquals("", parsed.get(3).timestamp, "testParser_3_ts");
        assertEquals("Call dentist", parsed.get(3).message, "testParser_3_msg");

        assertTrue(!parsed.get(4).active, "testParser_4_inactive");
        assertEquals("Already done", parsed.get(4).message, "testParser_4_msg");

        assertEquals("Pack charger", parsed.get(5).message, "testParser_5_msg");
    }

    private static void testReconcileAndDeliveredCap() {
        List<JournalReminderParser.ParsedReminder> parsed = Arrays.asList(
                new JournalReminderParser.ParsedReminder("2026-12-27T18:00:00Z", "Schedule appointments", true),
                new JournalReminderParser.ParsedReminder("2026-12-27T10:00:00Z", "Done item", false),
                new JournalReminderParser.ParsedReminder("2026-12-27T19:00:00Z", "Schedule appointments", true));

        JournalReminderReconciler.ReconcileResult first =
                JournalReminderReconciler.reconcile(Collections.<String>emptyList(), parsed);
        assertEquals(2, first.totalActiveCount, "testReconcile_firstActive");
        assertEquals(2, first.newCount, "testReconcile_firstNew");

        // Partial delivery: only the first reminder was notified.
        List<String> afterPartial = JournalReminderReconciler.markDelivered(
                Collections.<String>emptyList(),
                Collections.singletonList(first.newReminders.get(0)));
        JournalReminderReconciler.ReconcileResult second =
                JournalReminderReconciler.reconcile(afterPartial, parsed);
        assertEquals(2, second.totalActiveCount, "testReconcile_secondActive");
        assertEquals(1, second.newCount, "testReconcile_secondNew");
        assertEquals(
                "2026-12-27T19:00:00Z",
                second.newReminders.get(0).timestamp,
                "testReconcile_secondTs");

        // Delivered ID list is capped at MAX_DELIVERED_IDS, keeping newest entries.
        List<String> many = new ArrayList<>();
        for (int i = 0; i < JournalReminderReconciler.MAX_DELIVERED_IDS + 25; i++) {
            many.add("reminder:id-" + i);
        }
        List<String> capped = JournalReminderReconciler.markDelivered(
                many,
                Collections.<JournalReminderParser.ParsedReminder>emptyList());
        assertEquals(JournalReminderReconciler.MAX_DELIVERED_IDS, capped.size(), "testReconcile_capSize");
        assertEquals("reminder:id-25", capped.get(0), "testReconcile_capOldestKept");
        assertEquals(
                "reminder:id-" + (JournalReminderReconciler.MAX_DELIVERED_IDS + 24),
                capped.get(capped.size() - 1),
                "testReconcile_capNewestKept");
    }

    private static void testStateSerializationAndNotificationId() {
        List<String> ids = Arrays.asList("reminder:a|b", "reminder:line\\one");
        List<String> roundTripIds = ReminderState.deserializeIds(ReminderState.serializeIds(ids));
        assertEquals(2, roundTripIds.size(), "testState_idCount");
        assertEquals("reminder:a|b", roundTripIds.get(0), "testState_id0");
        assertEquals("reminder:line\\one", roundTripIds.get(1), "testState_id1");

        List<JournalReminderParser.ParsedReminder> reminders = Arrays.asList(
                new JournalReminderParser.ParsedReminder("2026-12-27T18:00:00Z", "A | B \\ C", true),
                new JournalReminderParser.ParsedReminder("", "Plain text", true));
        List<JournalReminderParser.ParsedReminder> roundTripReminders =
                ReminderState.deserializeReminders(ReminderState.serializeReminders(reminders));
        assertEquals(2, roundTripReminders.size(), "testState_remCount");
        assertEquals("A | B \\ C", roundTripReminders.get(0).message, "testState_rem0Msg");
        assertEquals("Plain text", roundTripReminders.get(1).message, "testState_rem1Msg");

        int notifId = ReminderState.notificationIdFor(reminders.get(0).id);
        assertTrue(notifId >= 20000, "testState_notifIdRange");
        assertEquals(notifId, ReminderState.notificationIdFor(reminders.get(0).id), "testState_notifIdStable");
    }

    private static void testEndToEndRemindersFetchWithEtag() throws Exception {
        final int[] step = new int[] {1};
        final String[] seenIfNoneMatch = new String[1];

        HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        server.createContext("/", new HttpHandler() {
            @Override
            public void handle(HttpExchange exchange) throws IOException {
                seenIfNoneMatch[0] = exchange.getRequestHeaders().getFirst("If-None-Match");
                if (step[0] == 2) {
                    exchange.getResponseHeaders().set("ETag", "\"rem-v1\"");
                    exchange.sendResponseHeaders(304, -1);
                    exchange.close();
                    return;
                }
                String bodyText = step[0] == 1
                        ? "## Active\n- [ ] 2026-12-27T18:00:00Z | First reminder\n"
                        : "## Active\n- [ ] 2026-12-27T18:00:00Z | First reminder\n"
                          + "- [ ] 2026-12-27T19:00:00Z | Second reminder\n";
                String etag = step[0] == 1 ? "\"rem-v1\"" : "\"rem-v2\"";
                byte[] body = bodyText.getBytes(StandardCharsets.UTF_8);
                exchange.getResponseHeaders().set("Content-Type", "application/vnd.github.raw+json");
                exchange.getResponseHeaders().set("ETag", etag);
                exchange.sendResponseHeaders(200, body.length);
                try (OutputStream os = exchange.getResponseBody()) {
                    os.write(body);
                }
            }
        });
        server.start();

        try {
            String base = "http://127.0.0.1:" + server.getAddress().getPort();
            JournalSyncConfig cfg = new JournalSyncConfig(
                    base,
                    "freylint",
                    "journal",
                    "main",
                    "journal.qmd",
                    "reminders.md",
                    "tok");

            // Initial fetch -> 200 OK.
            GitHubJournalClient.FetchResult f1 = GitHubJournalClient.fetchReminders(cfg, "");
            assertTrue(!f1.notModified, "testE2E_f1Modified");
            assertEquals("\"rem-v1\"", f1.etag, "testE2E_f1Etag");
            JournalReminderReconciler.ReconcileResult r1 = JournalReminderReconciler.reconcile(
                    Collections.<String>emptyList(),
                    JournalReminderParser.parse(f1.content));
            assertEquals(1, r1.newCount, "testE2E_r1New");

            // Second fetch with ETag -> 304 Not Modified.
            step[0] = 2;
            GitHubJournalClient.FetchResult f2 = GitHubJournalClient.fetchReminders(cfg, f1.etag);
            assertEquals("\"rem-v1\"", seenIfNoneMatch[0], "testE2E_sentIfNoneMatch");
            assertTrue(f2.notModified, "testE2E_f2NotModified");

            // Third fetch after reminders.md update -> 200 OK with only new reminder surfaced.
            step[0] = 3;
            GitHubJournalClient.FetchResult f3 = GitHubJournalClient.fetchReminders(cfg, f2.etag);
            assertTrue(!f3.notModified, "testE2E_f3Modified");
            assertEquals("\"rem-v2\"", f3.etag, "testE2E_f3Etag");
            JournalReminderReconciler.ReconcileResult r3 = JournalReminderReconciler.reconcile(
                    r1.nextDeliveredIds,
                    JournalReminderParser.parse(f3.content));
            assertEquals(2, r3.totalActiveCount, "testE2E_r3Active");
            assertEquals(1, r3.newCount, "testE2E_r3New");
            assertEquals("Second reminder", r3.newReminders.get(0).message, "testE2E_r3Msg");
        } finally {
            server.stop(0);
        }
    }
}
