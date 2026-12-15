"""Tasks: the Jira ticket queue (owner decision 4 Dec 2026, verbatim choice: "Tickets assigned to you plus
unassigned open ones in your service-desk projects, newest first, filterable by status/project; each opens a detail
with 'Work on it'"), and "Work on it": a new chat whose composer holds the ticket's request, sent only by the owner.

Isolated HTTP fixtures only. Run after rebuilding: python tests/test_tasks.py
"""
import os
import unittest
from pathlib import Path
from urllib.parse import urlparse

from playwright.sync_api import expect

import test_chat_navigation as navigation

TICKETS = [
    {"provider": "jira", "key": "SUP-26", "summary": "Matrix request 11042235", "status": "Waiting for support",
     "ticket_type": "[System] Service request", "priority": "Medium", "assignee": None, "reporter": "r",
     "project_key": "SUP", "project_name": "Support", "created_at": "2026-11-05T05:36:28.765+0700"},
    {"provider": "jira", "key": "SUP-25", "summary": "Matrix check 11042144", "status": "Pending",
     "ticket_type": "Task", "priority": "Highest", "assignee": "Alifio Y.A.S", "reporter": "r",
     "project_key": "SUP", "project_name": "Support", "created_at": "2026-11-05T04:52:58.344+0700"},
]


PLAN = {"ok": True, "schema": "ticket-work-plan.v1", "comments_read": True, "comment_count": 1,
        "ticket": {"key": "SUP-26", "summary": "Matrix request 11042235", "status": "Waiting for support"},
        "plan": "Check the Matrix account for the requester, then comment the result on SUP-26.",
        "request": "Check the Matrix account named in SUP-26 and fix its access, then comment the result on SUP-26. "
                   "Ask me before moving it to Done.",
        "drafted_by": "model"}


class TaskTests(navigation.ChatNavigationTests):
    def setUp(self):
        self.ticket_reads = []
        self.ticket_reply = None
        self.chat_creations = 0
        self.plan_reads = []
        self.plan_reply = (200, PLAN)
        super().setUp()
        self.page.set_default_timeout(5000)

    def route(self, route):
        request = route.request
        path = urlparse(request.url).path
        bundle = os.getenv("SUITE_TEST_BUNDLE")
        if bundle and request.url.startswith(self.base + "/") and path == "/js/app.js":
            route.fulfill(content_type="application/javascript", headers=navigation.SECURITY_HEADERS,
                          body=Path(bundle).read_text())
            return
        if path == "/api/v1/chats" and request.method == "POST" and request.url.startswith(self.base + "/api/"):
            self.chat_creations += 1
            route.fulfill(json={"chat": {"chat_id": "fixture-new", "title": "New chat"}})
            return
        if path.startswith("/api/v1/tickets/") and path.endswith("/work-plan") \
                and request.url.startswith(self.base + "/api/"):
            self.plan_reads.append(path)
            route.fulfill(status=self.plan_reply[0], json=self.plan_reply[1])
            return
        if path == "/api/v1/tickets/overview" and request.url.startswith(self.base + "/api/"):
            self.ticket_reads.append(urlparse(request.url).query)
            if self.ticket_reply is not None:
                route.fulfill(status=self.ticket_reply[0], json=self.ticket_reply[1])
                return
            route.fulfill(json={"ok": True, "schema": "tickets-overview.v1", "count": 2, "truncated": False,
                                "tickets": TICKETS})
            return
        super().route(route)

    def open_tasks(self):
        self.open_first_chat()
        self.page.locator(".sidebar-nav").get_by_role("button", name="Tasks", exact=True).click()
        expect(self.page.get_by_role("region", name="Jira tickets", exact=True)).to_be_visible()

    def test_the_queue_lists_tickets_newest_first_with_status_and_assignee(self):
        self.open_tasks()
        rows = self.page.locator(".ticket-row")
        expect(rows).to_have_count(2)
        expect(rows.first).to_contain_text("SUP-26")
        expect(rows.first).to_contain_text("Unassigned")
        expect(rows.nth(1)).to_contain_text("Alifio Y.A.S")
        self.assertEqual(self.ticket_reads, [""])
        self.assertEqual(self.errors, [])

    def test_filters_are_sent_as_status_and_project_only(self):
        self.open_tasks()
        filters = self.page.get_by_role("search", name="Filter tickets")
        filters.get_by_label("Status", exact=True).fill("Pending")
        filters.get_by_label("Project", exact=True).fill("SUP")
        filters.get_by_role("button", name="Apply", exact=True).click()
        expect(self.page.locator(".ticket-row")).to_have_count(2)
        self.assertEqual(self.ticket_reads[-1], "status=Pending&project=SUP")

    def test_create_ticket_opens_chat_with_unsent_starter_request(self):
        self.open_tasks()
        self.page.get_by_role("button", name="Create Jira ticket", exact=True).click()
        expect(self.page.locator("#messageInput")).to_have_value("Create a Jira ticket")
        self.assertEqual(self.chat_creations, 1)
        self.assertEqual(self.submissions, [])
        self.assertEqual(self.errors, [])

    def test_create_ticket_does_not_discard_an_existing_composer_draft(self):
        self.open_first_chat()
        self.page.locator("#messageInput").fill("Keep this request")
        self.page.locator(".sidebar-nav").get_by_role("button", name="Tasks", exact=True).click()
        self.page.get_by_role("button", name="Create Jira ticket", exact=True).click()
        expect(self.page.locator("#messageInput")).to_have_value("Keep this request")
        self.assertEqual(self.chat_creations, 0)
        self.assertEqual(self.submissions, [])

    def test_work_on_it_shows_janus_plan_and_the_exact_request_before_anything_is_sent(self):
        """Owner decision 4 Dec 2026: "Janus shows the plan and the exact request it will run; a 'Do it' button sends
        that request (editable first), then the usual approvals"."""
        self.open_tasks()
        self.page.locator(".ticket-row").first.get_by_role("button").first.click()
        detail = self.page.get_by_role("region", name="Ticket SUP-26")
        detail.get_by_role("button", name="Work on SUP-26", exact=True).click()
        plan = self.page.get_by_role("region", name="Plan for SUP-26")
        expect(plan).to_contain_text("Check the Matrix account for the requester, then comment the result on SUP-26.")
        expect(plan).to_contain_text("Read the ticket and 1 comment.")
        request = plan.get_by_label("Request Janus will run", exact=True)
        expect(request).to_have_value(PLAN["request"])
        self.assertEqual(self.plan_reads, ["/api/v1/tickets/SUP-26/work-plan"])
        # Nothing is sent and no chat is opened until the owner presses Do it.
        self.assertEqual(self.chat_creations, 0)
        self.assertEqual(self.submissions, [])
        request.fill("Check the Matrix account named in SUP-26, then comment the result on SUP-26.")
        plan.get_by_role("button", name="Do it", exact=True).click()
        expect(self.page.locator(".message-row.user").last).to_contain_text(
            "Check the Matrix account named in SUP-26, then comment the result on SUP-26.")
        self.assertEqual(self.chat_creations, 1)
        self.assertEqual([item["message"] for item in self.submissions],
                         ["Check the Matrix account named in SUP-26, then comment the result on SUP-26."])
        self.assertEqual(self.errors, [])

    def test_without_a_usable_draft_the_owner_writes_the_request(self):
        self.plan_reply = (200, {**PLAN, "drafted_by": "janus", "request": "",
                                 "plan": "Janus could not draft a plan for SUP-26. Write what Janus should do below."})
        self.open_tasks()
        self.page.locator(".ticket-row").first.get_by_role("button").first.click()
        self.page.get_by_role("button", name="Work on SUP-26", exact=True).click()
        plan = self.page.get_by_role("region", name="Plan for SUP-26")
        expect(plan).to_contain_text("Janus could not draft a plan for SUP-26. Write what Janus should do below.")
        expect(plan.get_by_role("button", name="Do it", exact=True)).to_be_disabled()
        plan.get_by_label("Request Janus will run", exact=True).fill('Comment on SUP-26: "Which Matrix room?"')
        plan.get_by_role("button", name="Do it", exact=True).click()
        expect(self.page.locator(".message-row.user").last).to_contain_text('Comment on SUP-26: "Which Matrix room?"')
        self.assertEqual([item["message"] for item in self.submissions], ['Comment on SUP-26: "Which Matrix room?"'])

    def test_a_plan_that_cannot_be_made_is_one_sentence_and_sends_nothing(self):
        self.plan_reply = (404, {"error": "ticket_not_found"})
        self.open_tasks()
        self.page.locator(".ticket-row").first.get_by_role("button").first.click()
        self.page.get_by_role("button", name="Work on SUP-26", exact=True).click()
        expect(self.page.get_by_role("region", name="Plan for SUP-26").get_by_role("alert")).to_have_text(
            "That ticket was not found in Jira.")
        expect(self.page.get_by_role("button", name="Do it", exact=True)).to_have_count(0)
        self.assertEqual(self.submissions, [])

    def test_a_missing_jira_is_one_plain_sentence(self):
        self.ticket_reply = (503, {"error": "tickets_not_configured"})
        self.open_tasks()
        expect(self.page.get_by_role("alert")).to_have_text(
            "Jira is not connected to this Janus. Ask the operator to set it up.")
        expect(self.page.locator(".ticket-row")).to_have_count(0)


def load_tests(loader, _tests, _pattern):
    return unittest.TestSuite(TaskTests(name) for name in loader.getTestCaseNames(TaskTests)
                             if name in TaskTests.__dict__)


if __name__ == "__main__":
    unittest.main(verbosity=2)
