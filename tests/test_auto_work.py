"""Built ticket Auto-work panel (owner direction, 15 Dec 2026) against isolated APIs: no application or provider effects.

The owner turns the queue and automatic completion on or off, queues a ticket by its key, and retries or cancels an
entry that needs them. Each change is sent once with the session's CSRF token, then the queue is read back; a lost
answer is never resent. Evidence of what Janus did is shown per ticket. Another account is told the panel is the
machine owner's.
"""
import copy
import unittest
from urllib.parse import urlparse

from playwright.sync_api import expect

import test_workflows as workflows

DONE, STUCK = "0123456789ab", "abcdefabcdef"
APPROVAL_CHAT = "0123456789abcdef" * 2   # a ticket's own auto-work chat, as Phoenix names it (32 lowercase hex)


def queue(state):
    entries = [
        {"id": DONE, "ticket_key": "SUP-41", "summary": "VM 105 is down", "state": "completed", "source": "label",
         "attempts": 1, "max_attempts": 3, "result_commented": True, "auto_completed": True,
         "completion_note": "auto_complete", "last_error": None, "updated_at": "2026-12-16T08:00:00Z",
         "evidence": ["proxmox_guest_start: Started QEMU VM 105 (lab-web); it is running."]},
        {"id": STUCK, "ticket_key": "SUP-42", "summary": "Reset Bob's VPN", "state": state["stuck"],
         "source": "owner", "attempts": 1, "max_attempts": 3, "result_commented": False, "auto_completed": False,
         "completion_note": None, "last_error": "no_change_made" if state["stuck"] == "needs_owner" else None,
         "updated_at": "2026-12-16T08:05:00Z", "evidence": []},
    ]
    entries += state["added"]
    return {"schema": "janus-ticket-queue.v1", "owner_configured": True, "enabled": state["enabled"],
            "auto_complete": state["auto_complete"], "paused": False,
            "running": state["enabled"], "max_attempts": 3, "retry_delay_seconds": 30, "done_status": "Done",
            "counts": {}, "entries": entries}


class AutoWorkTests(workflows.WorkflowTests):
    def setUp(self):
        self.queue_state = {"enabled": False, "auto_complete": False, "stuck": "needs_owner", "added": []}
        self.queue_reads, self.queue_writes = 0, []
        self.queue_owner = "fixture-owner"
        self.drop_next_change = False
        self.complete_reply = (502, {"error": "ticket_completion_outcome_unknown",
                                     "message": "The ticket could not be completed."})
        super().setUp()

    def route(self, route):
        request, path = route.request, urlparse(route.request.url).path
        if path == f"/api/v2/chats/{APPROVAL_CHAT}/history":
            route.fulfill(json={"messages": [{"role": "user", "content": "Ticket SUP-44 approval chat"}]})
            return
        if request.url.startswith(self.base + "/api/v1/ticket-queue"):
            if self.owner != self.queue_owner:
                route.fulfill(status=403, json={"error": "ticket_queue_owner_only",
                                                "message": "Only the machine owner steers ticket automation."})
                return
            if path == "/api/v1/ticket-queue" and request.method == "GET":
                self.queue_reads += 1
                route.fulfill(json=queue(self.queue_state))
                return
            command = path.removeprefix("/api/v1/ticket-queue/")
            body = request.post_data_json or {}
            self.queue_writes.append({"command": command, "body": copy.deepcopy(body),
                                      "csrf": request.headers.get("x-csrf-token")})
            if command == "config":
                self.queue_state.update({key: value for key, value in body.items()
                                         if key in {"enabled", "auto_complete"}})
            elif command == "enqueue" and body.get("ticket_key") == "SUP-41":
                route.fulfill(status=409, json={"error": "ticket_already_queued",
                                                "message": "SUP-41 is already in the queue."})
                return
            elif command == "enqueue":
                self.queue_state["added"].append({"id": "fedcba987654", "ticket_key": body["ticket_key"],
                                                  "state": "queued", "source": "owner", "attempts": 0,
                                                  "max_attempts": 3})
            elif command == "entries/complete":
                route.fulfill(status=self.complete_reply[0], json=self.complete_reply[1])
                return
            elif command == "entries/retry":
                self.queue_state["stuck"] = "queued"
            if self.drop_next_change:
                self.drop_next_change = False
                route.abort()                       # the change happened; its answer is lost
                return
            route.fulfill(json={"ok": True})
            return
        super().route(route)

    def open_panel(self):
        self.open_first_chat()
        self.open_automation_page()
        expect(self.page.get_by_role("region", name="Ticket auto-work")).to_be_visible()
        expect(self.page.locator(".ticket-queue-entry")).to_have_count(2)

    def test_the_owner_sees_each_ticket_with_its_state_and_evidence(self):
        self.open_panel()
        region = self.page.get_by_role("region", name="Ticket auto-work")
        done = region.locator('.ticket-queue-entry[data-ticket="SUP-41"]')
        expect(done).to_contain_text("Done")
        expect(done).to_contain_text("from its janus label")
        expect(done).to_contain_text("result commented")
        expect(done.get_by_role("list", name="What Janus did on SUP-41")).to_contain_text(
            "proxmox_guest_start: Started QEMU VM 105 (lab-web); it is running.")
        stuck = region.locator('.ticket-queue-entry[data-ticket="SUP-42"]')
        expect(stuck).to_contain_text("Needs you")
        expect(stuck).to_contain_text("Janus only read; the requested change did not happen.")
        # A finished ticket offers no action; the stuck one offers Retry and Cancel.
        expect(done.get_by_role("button")).to_have_count(0)
        expect(stuck.get_by_role("button", name="Retry SUP-42")).to_be_visible()
        expect(stuck.get_by_role("button", name="Cancel SUP-42")).to_be_visible()
        self.assertEqual(self.queue_writes, [])
        self.assert_clean()

    def test_each_switch_is_sent_once_with_csrf_and_read_back(self):
        self.open_panel()
        region = self.page.get_by_role("region", name="Ticket auto-work")
        region.locator('[data-switch="enabled"] input').click()
        expect(self.page.get_by_text("Auto-work turned on.", exact=True)).to_be_visible()
        expect(region.locator('[data-switch="enabled"] input')).to_be_checked()
        region.locator('[data-switch="auto_complete"] input').click()
        expect(self.page.get_by_text("Finished tickets now move to Done.", exact=True)).to_be_visible()
        expect(region.locator('[data-switch="auto_complete"] input')).to_be_checked()
        self.assertEqual([(w["command"], w["body"], w["csrf"]) for w in self.queue_writes],
                         [("config", {"enabled": True}, "fixture-csrf"),
                          ("config", {"auto_complete": True}, "fixture-csrf")])
        self.assert_clean()

    def test_queue_a_ticket_retry_one_and_a_refusal_keeps_the_ais_sentence(self):
        self.open_panel()
        key = self.page.locator("#ticketQueueKey")
        key.fill("sup-50")
        self.page.get_by_role("button", name="Queue ticket", exact=True).click()
        expect(self.page.get_by_text("SUP-50 queued.", exact=True)).to_be_visible()
        expect(self.page.locator('.ticket-queue-entry[data-ticket="SUP-50"]')).to_contain_text("Waiting")
        key.fill("SUP-41")
        self.page.get_by_role("button", name="Queue ticket", exact=True).click()
        expect(self.page.get_by_text("SUP-41 is already in the queue.", exact=True)).to_be_visible()
        self.page.get_by_role("button", name="Retry SUP-42", exact=True).click()
        expect(self.page.get_by_text("SUP-42 queued again.", exact=True)).to_be_visible()
        expect(self.page.locator('.ticket-queue-entry[data-ticket="SUP-42"]')).to_contain_text("Waiting")
        self.assertEqual([(w["command"], w["body"]) for w in self.queue_writes],
                         [("enqueue", {"ticket_key": "SUP-50"}), ("enqueue", {"ticket_key": "SUP-41"}),
                          ("entries/retry", {"entry_id": STUCK})])
        self.errors = [error for error in self.errors if "409" not in error]
        self.assert_clean()

    def test_a_lost_answer_is_never_resent_and_the_panel_shows_what_the_server_holds(self):
        self.open_panel()
        self.drop_next_change = True
        self.page.get_by_role("region", name="Ticket auto-work").locator('[data-switch="enabled"] input').click()
        expect(self.page.get_by_text("Auto-work turned on is unconfirmed: the server did not answer.",
                                     exact=False)).to_be_visible()
        # The change did happen: the read-back shows it; it was sent exactly once.
        expect(self.page.locator('[data-switch="enabled"] input')).to_be_checked()
        self.assertEqual([w["command"] for w in self.queue_writes], ["config"])
        self.errors = [error for error in self.errors if "ERR_FAILED" not in error and "Failed to load" not in error]
        self.assert_clean()

    def test_a_ticket_that_could_not_be_closed_says_why(self):
        """Contract audit, 29 Dec 2026 (D9): the owner read "unconfirmed (HTTP 503)" instead of the reason."""
        self.queue_state["added"].append({"id": "fedcba987654", "ticket_key": "SUP-45", "state": "completed",
                                          "source": "label", "attempts": 1, "max_attempts": 3,
                                          "auto_completed": False, "completion_note": "auto_complete_off"})
        self.open_first_chat()
        self.open_automation_page()
        region = self.page.get_by_role("region", name="Ticket auto-work")
        answers = [
            (self.complete_reply, "The outcome could not be confirmed; check the ticket before retrying."),
            ((503, {"error": "tickets_not_configured", "message": "The ticket could not be completed."}),
             "Jira is not connected to this Janus."),
            # Phoenix answers this itself when the AI did not: nobody knows what happened.
            ((503, {"error": "ticket_queue_unavailable"}), "SUP-45 marked complete is unconfirmed (HTTP 503)."),
        ]
        for reply, words in answers:
            with self.subTest(code=reply[1]["error"]):
                self.complete_reply = reply
                region.get_by_role("button", name="Mark SUP-45 done", exact=True).click()
                expect(region.get_by_role("alert")).to_contain_text(words)
        self.assertEqual([w["command"] for w in self.queue_writes], ["entries/complete"] * len(answers))
        self.errors = [error for error in self.errors if "502" not in error and "503" not in error]
        self.assert_clean()

    def test_an_entry_waiting_for_approval_opens_its_own_chat(self):
        """The approval card lives in the ticket's own auto-work chat; the panel takes the owner straight there."""
        self.queue_state["added"].append({"id": "fedcba987654", "ticket_key": "SUP-44", "summary": "Start VM 103",
                                          "state": "awaiting_approval", "source": "label", "attempts": 1,
                                          "max_attempts": 3, "chat_id": APPROVAL_CHAT})
        self.open_first_chat()
        self.open_automation_page()
        region = self.page.get_by_role("region", name="Ticket auto-work")
        waiting = region.locator('.ticket-queue-entry[data-ticket="SUP-44"]')
        expect(waiting).to_contain_text("Waiting for your approval")
        # Only the waiting entry offers it: a finished one and one without its chat do not.
        expect(region.locator('.ticket-queue-entry[data-ticket="SUP-41"]').get_by_role(
            "button", name="Open the chat of SUP-41")).to_have_count(0)
        expect(region.locator('.ticket-queue-entry[data-ticket="SUP-42"]').get_by_role(
            "button", name="Open the chat of SUP-42")).to_have_count(0)
        waiting.get_by_role("button", name="Open the chat of SUP-44", exact=True).click()
        expect(self.page.get_by_text("Ticket SUP-44 approval chat", exact=True)).to_be_visible()
        expect(self.page.get_by_role("region", name="Ticket auto-work")).to_have_count(0)
        self.assertEqual(self.queue_writes, [])
        self.assert_clean()

    def test_another_account_is_told_the_panel_belongs_to_the_owner(self):
        self.queue_owner = "someone-else"
        self.open_first_chat()
        self.open_automation_page()
        expect(self.page.get_by_text("Ticket auto-work belongs to this machine's owner account.",
                                     exact=True)).to_be_visible()
        expect(self.page.locator(".ticket-queue-entry")).to_have_count(0)
        expect(self.page.locator("#ticketQueueKey")).to_have_count(0)
        self.assertEqual(self.queue_writes, [])
        self.errors = [error for error in self.errors if "403" not in error]
        self.assert_clean()


def load_tests(loader, _tests, _pattern):
    return unittest.TestSuite(AutoWorkTests(name) for name in loader.getTestCaseNames(AutoWorkTests)
                             if name in AutoWorkTests.__dict__)


if __name__ == "__main__":
    unittest.main()
