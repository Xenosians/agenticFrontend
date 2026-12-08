"""Built Automation board (SRS 2.0 FR-141, slice 1) against isolated APIs: no application or provider effects.

The owner reads what Janus did on its own and what runs next, pauses (a reason is required) and resumes every
automatic action, and undoes one action that has an undo. Each change is sent once with the session's CSRF token, then
the board is read back; a lost answer is never resent. Another account is told the board belongs to the owner.
"""
import copy
import unittest
from urllib.parse import urlparse

from playwright.sync_api import expect

import test_workflows as workflows

PROMOTION, STOP = "ab12cd34ef56", "0123456789ab"


def board(paused=None, undone=False):
    recent = [
        {"id": PROMOTION, "at": "2026-12-08T03:41:02Z", "action": "specialist_promoted", "subject": "cli-specialist",
         "reason": "held-out 8/8, serving 7/8", "details": {}, "undoable": not undone},
        {"id": STOP, "at": "2026-12-08T02:34:07Z", "action": "lab_vm_stopped", "subject": "102 janus-ci-build",
         "reason": "CI finished", "details": {}, "undoable": False}]
    if undone:
        recent.insert(0, {"id": "fedcba987654", "at": "2026-12-08T04:10:00Z", "action": "action_undone",
                          "subject": "cli-specialist", "reason": "the owner undid it", "details": {},
                          "undoable": False})
    return {"owner": True, "paused": paused, "recent": recent,
            "schedule": [{"kind": "model_store_sync", "every_seconds": 900.0, "due_in_seconds": 0.0},
                         {"kind": "ci", "every_seconds": 3600.0, "due_in_seconds": 1500.0},
                         {"kind": "lab_scan", "every_seconds": 28800.0, "due_in_seconds": 26000.0}],
            "idle_ready": True, "gpu": {"active": False, "queue_depth": 0},
            "latest_specialist_cycle": {"specialist": "cli", "outcome": "waiting_for_agent"}}


class AutomationBoardTests(workflows.WorkflowTests):
    def setUp(self):
        self.board_state: dict = {"paused": None, "undone": False}
        self.board_reads, self.board_writes = 0, []
        self.board_owner = "fixture-owner"
        self.drop_next_change = False
        self.undo_refusal = None
        super().setUp()

    def route(self, route):
        request, path = route.request, urlparse(route.request.url).path
        if request.url.startswith(self.base + "/api/v1/automation"):
            if self.owner != self.board_owner:
                route.fulfill(status=403, json={"error": "automation_owner_only"})
                return
            if path == "/api/v1/automation" and request.method == "GET":
                self.board_reads += 1
                route.fulfill(json=board(self.board_state["paused"], self.board_state["undone"]))
                return
            command = path.rsplit("/", 1)[-1]
            body = request.post_data_json or {}
            self.board_writes.append({"command": command, "body": copy.deepcopy(body),
                                      "csrf": request.headers.get("x-csrf-token")})
            if command == "pause":
                self.board_state["paused"] = {"by": self.owner, "reason": body["reason"], "at": "2026-12-08T04:00:00Z"}
            elif command == "resume":
                self.board_state["paused"] = None
            elif command == "undo" and self.undo_refusal is None:
                self.board_state["undone"] = True
            if self.drop_next_change:
                self.drop_next_change = False
                route.abort()                       # the change happened; its answer is lost
                return
            if command == "undo" and self.undo_refusal is not None:
                route.fulfill(status=409, json={"error": "automation_undo_refused", "reason": self.undo_refusal})
                return
            route.fulfill(json={"paused": self.board_state["paused"], "ok": True})
            return
        super().route(route)

    def open_board(self):
        self.open_first_chat()
        self.open_automation_page()
        expect(self.page.get_by_role("region", name="Automation board")).to_be_visible()
        expect(self.page.locator(".automation-board-entry")).to_have_count(2)

    def test_the_owner_reads_what_janus_did_and_what_runs_next(self):
        self.open_board()
        region = self.page.get_by_role("region", name="Automation board")
        expect(region.locator(".automation-board-entry").first).to_contain_text("Specialist promoted")
        expect(region.locator(".automation-board-entry").first).to_contain_text("cli-specialist")
        expect(region.locator('[data-kind="ci"]')).to_contain_text("in 25 min")
        expect(region.locator('[data-kind="lab_scan"]')).to_contain_text("every 8 h")
        expect(region.get_by_text("Latest specialist training: cli: waiting for agent.", exact=False)).to_be_visible()
        # Only the action with an undo offers one: the promotion, not the VM stop.
        expect(region.get_by_role("button", name="Undo", exact=False)).to_have_count(1)
        expect(region.locator(f'.automation-board-entry[data-id="{PROMOTION}"] button')).to_have_text("Undo")
        expect(region.locator(f'.automation-board-entry[data-id="{STOP}"] button')).to_have_count(0)
        self.assertEqual(self.board_writes, [])
        self.assert_clean()

    def test_a_pause_needs_a_reason_is_sent_once_and_the_board_reads_it_back(self):
        self.open_board()
        pause = self.page.get_by_role("button", name="Pause", exact=True)
        expect(pause).to_be_disabled()
        self.page.locator("#automationPauseReason").fill("Travelling this week")
        pause.click()
        expect(self.page.get_by_text("Automatic actions paused.", exact=True)).to_be_visible()
        expect(self.page.get_by_text("Paused since 2026-12-08T04:00:00Z: Travelling this week. "
                                     "Canary rollbacks still run.", exact=True)).to_be_visible()
        expect(self.page.locator('[data-kind="ci"]')).to_contain_text("paused")
        self.page.get_by_role("button", name="Resume automatic actions", exact=True).click()
        expect(self.page.get_by_text("Automatic actions resumed.", exact=True)).to_be_visible()
        expect(self.page.locator("#automationPauseReason")).to_be_visible()
        self.assertEqual([(w["command"], w["body"], w["csrf"]) for w in self.board_writes],
                         [("pause", {"reason": "Travelling this week"}, "fixture-csrf"),
                          ("resume", {}, "fixture-csrf")])
        self.assert_clean()

    def test_an_undo_is_sent_once_and_a_refusal_says_why(self):
        self.open_board()
        self.undo_refusal = "not_serving"
        self.page.get_by_role("button", name="Undo Specialist promoted cli-specialist", exact=True).click()
        expect(self.page.get_by_text("A later change replaced it; undo the later one first.", exact=True)).to_be_visible()
        self.undo_refusal = None
        self.page.get_by_role("button", name="Undo Specialist promoted cli-specialist", exact=True).click()
        expect(self.page.get_by_text("Action undone.", exact=True)).to_be_visible()
        expect(self.page.locator('.automation-board-entry[data-action="action_undone"]')).to_have_count(1)
        expect(self.page.get_by_role("button", name="Undo", exact=False)).to_have_count(0)
        self.assertEqual([(w["command"], w["body"]) for w in self.board_writes],
                         [("undo", {"action_id": PROMOTION}), ("undo", {"action_id": PROMOTION})])
        self.assert_clean()

    def test_a_lost_answer_is_never_resent_and_the_board_shows_what_the_server_holds(self):
        self.open_board()
        self.drop_next_change = True
        self.page.locator("#automationPauseReason").fill("Maintenance")
        self.page.get_by_role("button", name="Pause", exact=True).click()
        expect(self.page.get_by_text("Automatic actions paused is unconfirmed: the server did not answer.",
                                     exact=False)).to_be_visible()
        # The pause did happen: the read-back shows it; it was sent exactly once.
        expect(self.page.get_by_role("button", name="Resume automatic actions", exact=True)).to_be_visible()
        self.assertEqual([w["command"] for w in self.board_writes], ["pause"])
        self.errors = [error for error in self.errors if "ERR_FAILED" not in error and "Failed to load" not in error]
        self.assert_clean()

    def test_another_account_is_told_the_board_belongs_to_the_owner(self):
        self.board_owner = "someone-else"
        self.open_first_chat()
        self.open_automation_page()
        expect(self.page.get_by_text("The automation board belongs to this machine's owner account.",
                                     exact=True)).to_be_visible()
        expect(self.page.locator(".automation-board-entry")).to_have_count(0)
        expect(self.page.locator("#automationPauseReason")).to_have_count(0)
        # The workflow editor below still works for this account.
        expect(self.page.locator(".workflow-panel h2.page-title")).to_have_text("Automation")
        self.assertEqual(self.board_writes, [])
        self.assert_clean()


def load_tests(loader, _tests, _pattern):
    return unittest.TestSuite(AutomationBoardTests(name) for name in loader.getTestCaseNames(AutomationBoardTests)
                             if name in AutomationBoardTests.__dict__)


if __name__ == "__main__":
    unittest.main()
