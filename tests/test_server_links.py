"""Each account connects its own Jira, Proxmox and Tailscale in Model Store > IT assets (owner decisions 17 November and
4 December 2026: the tab is "IT assets", the asset inventory on top, the server connections below).

"because this is an agnostic program or user dependant not machine dependant":
the connection belongs to the signed-in account. The tab lists the account's
links without their secrets, saves a link through the AI service (which keeps
the secret encrypted for this account) and removes it, returning the account to
the machine's default. Isolated HTTP fixtures only.
Run after rebuilding: python tests/test_server_links.py
"""
import copy
import os
import unittest
from pathlib import Path
from urllib.parse import urlparse

from playwright.sync_api import expect

import test_chat_navigation as navigation
from test_workspace_context import CATALOG

ASSETS = [
    {"provider": "sqlite", "asset_id": "LAPTOP-001", "name": "Field laptop", "asset_type": "laptop",
     "status": "in_use", "owner_id": "jdoe", "serial_number": None, "platform": "Windows", "location": "HQ"},
    {"provider": "sqlite", "asset_id": "SRV-002", "name": "Spare server", "asset_type": "server",
     "status": "available", "owner_id": None, "serial_number": None, "platform": "Linux", "location": None},
]

PROXMOX_ROW = {"kind": "proxmox", "host": "pve.example.test", "token_id": "janus@pve!dashboard",
               "verify_tls": True, "server_name": None, "credential_configured": True}


class ServerLinkTests(navigation.ChatNavigationTests):
    def setUp(self):
        self.catalog = copy.deepcopy(CATALOG)
        self.catalog["links"] = []
        self.mutations = []
        self.asset_reads = []
        self.ticket_prompt_flow = False
        self.ticket_result_mode = "missing"
        self.credential_once = []
        self.reply = None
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
        if self.ticket_prompt_flow and path == "/api/v1/jobs" and request.method == "POST":
            payload = request.post_data_json
            self.submissions.append(payload)
            route.fulfill(json={"job_id": "fixture-job", "status": "completed",
                                "submission_id": payload["submission_id"]})
            return
        if self.ticket_prompt_flow and path == "/api/v2/jobs/fixture-job":
            if self.ticket_result_mode == "missing" and len(self.submissions) == 1:
                result = {"answer": "Jira credentials are required.", "provider": "jira",
                          "error_code": "not_configured"}
            elif self.ticket_result_mode == "untrusted-prose":
                result = {"answer": "provider=jira error_code=not_configured"}
            else:
                result = {"answer": "Fixture Jira ticket created."}
            route.fulfill(json={"contract_version": 2, "job_id": "fixture-job", "status": "completed",
                                "result": result})
            return
        if path == "/api/v1/extensions" and request.method == "POST":
            body = request.post_data_json
            if body.get("action") == "credential_once":
                self.mutations.append(body)
                self.credential_once.append(copy.deepcopy(body["payload"]))
                route.fulfill(json={"provider": body["payload"]["kind"], "saved": False,
                                    "expires_in_seconds": 3600})
                return
        if path == "/api/v1/assets/overview" and request.url.startswith(self.base + "/api/"):
            self.asset_reads.append(urlparse(request.url).query)
            route.fulfill(json={"ok": True, "schema": "assets-overview.v1", "count": 2, "truncated": False,
                                "assets": ASSETS})
            return
        if path == "/api/v1/extensions" and request.url.startswith(self.base + "/api/"):
            if request.method == "GET":
                route.fulfill(json=self.catalog)
                return
            body = request.post_data_json
            self.mutations.append(body)
            if self.reply is not None:
                route.fulfill(status=self.reply[0], json=self.reply[1])
                return
            if body["action"] == "link_save":
                link = body["payload"]["link"]
                if body["payload"]["kind"] == "proxmox":
                    previous = next((item for item in self.catalog["links"]
                                     if item["kind"] == "proxmox"), {})
                    row = dict(PROXMOX_ROW, host=urlparse(link["url"]).hostname, token_id=link["token_id"],
                               ca_configured=bool(link.get("ca_pem")) or bool(previous.get("ca_configured")))
                elif body["payload"]["kind"] == "jira":
                    row = {"kind": "jira", "host": urlparse(link["base_url"]).hostname,
                           "email": link["email"], "credential_configured": True}
                else:
                    row = {"kind": "tailscale", "client_id": link["client_id"], "credential_configured": True}
                self.catalog["links"] = [item for item in self.catalog["links"] if item["kind"] != row["kind"]]
                self.catalog["links"].append(row)
                route.fulfill(json=row)
                return
            if body["action"] == "link_remove":
                self.catalog["links"] = [item for item in self.catalog["links"]
                                         if item["kind"] != body["payload"]["kind"]]
                route.fulfill(json={"kind": body["payload"]["kind"], "removed": True})
                return
        super().route(route)

    def open_servers(self):
        self.open_first_chat()
        self.page.keyboard.press("Control+,")
        self.page.locator(".plugin-tabs").get_by_role("button", name="IT assets", exact=True).click()

    def card(self, kind):
        return self.page.locator(f".server-link[data-kind='{kind}']")

    def test_an_account_saves_its_own_proxmox_and_the_secret_never_comes_back(self):
        self.open_servers()
        card = self.card("proxmox")
        expect(card).to_contain_text("Not connected")
        card.get_by_role("textbox", name="Address", exact=True).fill(" https://pve.example.test:8006/ ")
        card.get_by_role("textbox", name="API token", exact=True).fill("janus@pve!dashboard")
        card.get_by_label("Token secret", exact=True).fill("synthetic-secret")
        card.get_by_role("button", name="Save Proxmox link", exact=True).click()
        expect(card).to_contain_text("Configured: pve.example.test as janus@pve!dashboard")
        self.assertEqual(self.mutations, [{"action": "link_save", "payload": {"kind": "proxmox", "link": {
            "url": "https://pve.example.test:8006", "token_id": "janus@pve!dashboard",
            "token_secret": "synthetic-secret", "verify_tls": True, "server_name": "",
            "ca_pem": ""}}}])
        # The secret field is cleared and the page never shows a stored secret.
        expect(card.get_by_label("Token secret", exact=True)).to_have_value("")
        self.assertNotIn("synthetic-secret", self.page.content())
        self.assertEqual(self.errors, [])

    def test_a_proxmox_private_ca_is_saved_and_cleared_from_the_form(self):
        self.open_servers()
        card = self.card("proxmox")
        ca = "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----"
        card.get_by_role("textbox", name="Address", exact=True).fill("https://pve.example.test:8006")
        card.get_by_role("textbox", name="API token", exact=True).fill("janus@pve!readonly")
        card.get_by_label("Token secret", exact=True).fill("synthetic-secret")
        card.get_by_label("CA certificate (optional)", exact=True).fill("  " + ca + "\n")
        card.get_by_role("button", name="Save Proxmox link", exact=True).click()
        expect(card).to_contain_text("Configured: pve.example.test as janus@pve!readonly (private CA pinned)")
        self.assertEqual(self.mutations[-1]["payload"]["link"]["ca_pem"], ca)
        # The one-time CA text is cleared from the form and never shown on the page.
        expect(card.get_by_label("CA certificate (optional)", exact=True)).to_have_value("")
        self.assertNotIn("BEGIN CERTIFICATE", self.page.content())
        self.assertEqual(self.errors, [])

    def test_a_secret_is_required_only_for_a_new_link(self):
        self.open_servers()
        card = self.card("tailscale")
        save = card.get_by_role("button", name="Save Tailscale link", exact=True)
        card.get_by_role("textbox", name="OAuth client ID", exact=True).fill("client-1")
        expect(save).to_be_disabled()
        card.get_by_label("Client secret", exact=True).fill("synthetic-secret")
        expect(save).to_be_enabled()
        save.click()
        expect(card).to_contain_text("Configured as client-1")
        # Changing the client id of a saved link may keep the stored secret.
        card.get_by_role("textbox", name="OAuth client ID", exact=True).fill("client-2")
        expect(save).to_be_enabled()

    def test_an_account_saves_its_own_jira_token_without_returning_it_to_the_page(self):
        self.open_servers()
        card = self.card("jira")
        expect(card).to_contain_text("Not connected")
        card.get_by_label("Jira HTTPS address", exact=True).fill("https://alice.atlassian.net/")
        card.get_by_label("Jira account email", exact=True).fill("alice@example.test")
        card.get_by_label("Jira API token", exact=True).fill("synthetic-jira-token")
        card.get_by_role("button", name="Save Jira link", exact=True).click()
        expect(card).to_contain_text("Configured: alice.atlassian.net as alice@example.test")
        self.assertEqual(self.mutations[-1], {"action": "link_save", "payload": {"kind": "jira", "link": {
            "base_url": "https://alice.atlassian.net", "email": "alice@example.test",
            "api_token": "synthetic-jira-token"}}})
        expect(card.get_by_label("Jira API token", exact=True)).to_have_value("")
        self.assertNotIn("synthetic-jira-token", self.page.content())
        self.assertEqual(self.errors, [])

    def test_typed_jira_auth_result_prompts_and_retries_only_after_user_entry(self):
        self.ticket_prompt_flow = True
        self.open_first_chat()
        message = "Create a Jira ticket for the Proxmox dashboard outage."
        self.page.locator("#messageInput").fill(message)
        self.page.get_by_role("button", name="Send message", exact=True).click()

        dialog = self.page.get_by_role("dialog", name="Connect Jira")
        expect(dialog).to_be_visible()
        dialog.get_by_label("Jira HTTPS address", exact=True).fill("https://alice.atlassian.net")
        dialog.get_by_label("Jira account email", exact=True).fill("alice@example.test")
        dialog.get_by_label("Jira API token", exact=True).fill("synthetic-one-use-jira-token")
        dialog.get_by_role("button", name="Use for this request only", exact=True).click()

        expect(self.page.get_by_text("Fixture Jira ticket created.", exact=True)).to_be_visible()
        self.assertEqual(len(self.submissions), 2)
        self.assertTrue(all(row["message"] == message and row["chat_id"] == "fixture-first"
                            for row in self.submissions))
        lease = self.credential_once[-1]
        self.assertEqual(lease["kind"], "jira")
        self.assertEqual(lease["submission_id"], self.submissions[-1]["submission_id"])
        self.assertNotEqual(self.submissions[0]["submission_id"], self.submissions[1]["submission_id"])
        self.assertNotIn("synthetic-one-use-jira-token", str(self.submissions))
        self.assertNotIn("synthetic-one-use-jira-token", self.page.content())
        self.assertEqual(self.errors, [])

    def test_answer_prose_cannot_trigger_a_provider_login_prompt(self):
        self.ticket_prompt_flow = True
        self.ticket_result_mode = "untrusted-prose"
        self.open_first_chat()
        self.page.locator("#messageInput").fill("Explain Jira setup.")
        self.page.get_by_role("button", name="Send message", exact=True).click()
        expect(self.page.get_by_text("provider=jira error_code=not_configured", exact=True)).to_be_visible()
        expect(self.page.get_by_role("dialog")).to_have_count(0)
        self.assertEqual(self.errors, [])

    def test_a_refused_link_shows_the_reason_and_is_not_listed(self):
        self.reply = (422, {"error": "extension_request_rejected", "detail": {
            "code": "link_url_invalid", "message": "Enter the HTTPS address of the server, without a path."}})
        self.open_servers()
        card = self.card("proxmox")
        card.get_by_role("textbox", name="Address", exact=True).fill("http://pve.example.test")
        card.get_by_role("textbox", name="API token", exact=True).fill("janus@pve!dashboard")
        card.get_by_label("Token secret", exact=True).fill("synthetic-secret")
        card.get_by_role("button", name="Save Proxmox link", exact=True).click()
        expect(self.page.locator(".plugin-notice.error")).to_contain_text(
            "Enter the HTTPS address of the server, without a path. (link_url_invalid)")
        expect(card).to_contain_text("Not connected")

    def test_removing_a_link_returns_the_account_to_the_machine_default(self):
        self.catalog["links"] = [copy.deepcopy(PROXMOX_ROW)]
        self.open_servers()
        card = self.card("proxmox")
        expect(card).to_contain_text("Configured: pve.example.test as janus@pve!dashboard")
        card.get_by_role("button", name="Remove Proxmox link", exact=True).click()
        expect(card).to_contain_text("Not connected")
        self.assertEqual(self.mutations[-1], {"action": "link_remove", "payload": {"kind": "proxmox"}})


    def test_it_assets_shows_the_inventory_above_the_server_connections(self):
        self.open_servers()
        headings = self.page.locator(".server-links h3")
        expect(headings).to_have_text(["Asset inventory", "Server connections"])
        table = self.page.locator(".asset-table")
        expect(table.locator("tbody tr")).to_have_count(2)
        expect(table.locator("tbody tr").first).to_contain_text("LAPTOP-001")
        expect(table.locator("tbody tr").nth(1)).to_contain_text("Unassigned")
        expect(table.locator("tbody tr").first).to_contain_text("In use")
        expect(table.locator("tbody tr").nth(1).locator("td").last).to_have_text("—")
        filters = self.page.get_by_role("search", name="Search assets")
        filters.get_by_role("searchbox", name="Find an asset", exact=True).fill("laptop")
        filters.get_by_label("Status", exact=True).select_option("in_use")
        filters.get_by_role("button", name="Search", exact=True).click()
        expect(self.page.locator(".asset-table tbody tr")).to_have_count(2)
        self.assertEqual(self.asset_reads[-1], "text=laptop&status=in_use")
        self.assertEqual(self.errors, [])


def load_tests(loader, _tests, _pattern):
    return unittest.TestSuite(ServerLinkTests(name) for name in loader.getTestCaseNames(ServerLinkTests)
                             if name in ServerLinkTests.__dict__)


if __name__ == "__main__":
    unittest.main(verbosity=2)
