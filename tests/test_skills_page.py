"""The Skill Library (FR-090): the owner's reusable guidance for answers, a section of the Store.

A skill is a SKILL.md file; the page lists the owner's skills with their version
and when they apply, writes a new one from a template or uploads a file, turns
one off or on, restores an older version and deletes one. Answers name the skill
versions that guided them. The operation catalog has its own page outside the app.
Isolated HTTP fixtures only; no deployment service, credential, provider or model.
Run after rebuilding: python tests/test_skills_page.py
"""
import copy
import hashlib
import json
import unittest
from urllib.parse import urlparse

from playwright.sync_api import expect

import test_chat_navigation as navigation
from test_statusbar import CONTRAST
from test_workspace_context import CATALOG

SKILL_TEXT = ("---\nname: password-reset\ndescription: How to answer password reset requests.\n"
              "triggers: [password reset, locked out]\n---\nConfirm the user's identity first.\n")


def version_id(name, number):
    """Each saved version has its own identity, as in the AI service."""
    return hashlib.md5(f"{name}:{number}".encode()).hexdigest()


def saved(name="password-reset", version=2, enabled=True, always=False, triggers=("password reset", "locked out")):
    versions = [{"id": version_id(name, number), "version": number, "sha256": "d" * 64}
                for number in range(version, 0, -1)]
    return {"name": name, "description": f"How to answer {name} requests.", "triggers": list(triggers),
            "always": always, "body": "Confirm the user's identity first.", "enabled": enabled,
            "text": SKILL_TEXT.replace("password-reset", name), "id": version_id(name, version), "version": version,
            "sha256": "d" * 64, "versions": versions}


class SkillsPageTests(navigation.ChatNavigationTests):
    def setUp(self):
        self.catalog = copy.deepcopy(CATALOG)
        self.catalog["skills"] = [saved(), saved("house-style", 1, always=True, triggers=())]
        self.commands = []
        self.reject = None
        self.answer_skills = []
        self.while_saving = None  # called while a switch change is being saved, before Phoenix answers
        super().setUp()
        self.page.set_default_timeout(5000)

    def route(self, route):
        request = route.request
        path = urlparse(request.url).path
        if path == "/api/v1/extensions" and request.url.startswith(self.base + "/api/"):
            if request.method == "GET":
                route.fulfill(json=self.catalog)
                return
            body = request.post_data_json
            self.commands.append(body)
            self.assertEqual(request.headers.get("x-csrf-token"), "fixture-csrf")
            if self.reject:
                route.fulfill(status=422, json={"error": "extension_request_rejected", "detail": self.reject})
                return
            action, payload = body["action"], body["payload"]
            skills = self.catalog["skills"]
            if action == "skill_save":
                name = payload["text"].split("name: ", 1)[1].split("\n", 1)[0]
                current = next((row for row in skills if row["name"] == name), None)
                row = saved(name, (current["version"] + 1) if current else 1)
                skills[:] = [item for item in skills if item["name"] != name] + [row]
                route.fulfill(json=row)
            elif action == "skill_enable":
                if self.while_saving:
                    self.while_saving()
                row = next(row for row in skills if row["name"] == payload["name"])
                row["enabled"] = payload["enabled"]
                route.fulfill(json=row)
            elif action == "skill_restore":
                row = next(row for row in skills if any(v["id"] == payload["id"] for v in row["versions"]))
                restored = saved(row["name"], row["version"] + 1)
                skills[:] = [item for item in skills if item["name"] != row["name"]] + [restored]
                route.fulfill(json=restored)
            elif action == "skill_delete":
                skills[:] = [item for item in skills if item["name"] != payload["name"]]
                route.fulfill(json={"deleted": payload["name"]})
            else:
                route.fulfill(status=500, json={"detail": "unexpected fixture action"})
            return
        if path == "/api/v2/jobs/fixture-job" and self.answer_skills:
            route.fulfill(json={"contract_version": 2, "job_id": "fixture-job", "status": "completed",
                                "result": {"answer": "Confirm Dana's identity first.", "skills": self.answer_skills}})
            return
        super().route(route)

    def open_skills(self):
        self.open_first_chat()
        self.page.locator(".sidebar").get_by_role("button", name="Store", exact=True).click()
        expect(self.page.locator(".workspace-title h1")).to_have_text("Store")
        self.page.get_by_role("tab", name="Skill Library", exact=True).click()
        expect(self.page.get_by_role("tabpanel", name="Skill Library")).to_be_visible()

    def skill(self, name):
        return self.page.locator(".skill-row").filter(has=self.page.locator(".skill-name", has_text=name))

    def test_the_sidebar_offers_the_model_store_and_the_one_store(self):
        self.open_first_chat()
        rail = self.page.locator(".sidebar-nav")
        labels = rail.locator(".nav-item").evaluate_all("nodes => nodes.map((node) => node.getAttribute('aria-label'))")
        self.assertEqual(labels[:5], ["New chat", "Search", "Tasks", "Model Store", "Store"])
        self.assertNotIn("Capabilities", labels)
        self.assertEqual(self.errors, [])

    def test_saved_skills_show_version_and_when_they_apply(self):
        self.open_skills()
        expect(self.page.locator(".skill-row")).to_have_count(2)
        reset = self.skill("password-reset")
        expect(reset).to_contain_text("Version 2")
        expect(reset).to_contain_text("Used when a request mentions: password reset, locked out")
        expect(reset).to_contain_text("How to answer password-reset requests.")
        expect(self.skill("house-style")).to_contain_text("Used for every answer")
        # The page says what a skill can and cannot do, once.
        expect(self.page.locator(".skills-view")).to_contain_text("never which operation runs")
        for selector in (".skill-meta", ".skills-note"):
            with self.subTest(selector=selector):
                self.assertGreaterEqual(self.page.evaluate(CONTRAST, selector), 4.5)
        self.assertEqual(self.commands, [])
        self.assertEqual(self.errors, [])

    def test_a_built_in_skill_is_marked_and_stays_the_owners_to_turn_off(self):
        built_in = saved("senior-engineer", 1)
        built_in["builtin"] = True
        self.catalog["skills"].append(built_in)
        self.open_skills()
        expect(self.skill("senior-engineer")).to_contain_text("Version 1 · Built in")
        expect(self.skill("password-reset")).not_to_contain_text("Built in")
        self.skill("senior-engineer").get_by_role("switch", name="Use senior-engineer", exact=True).click()
        expect(self.skill("senior-engineer")).to_contain_text("Version 1 · Off · Built in")
        self.assertEqual(self.commands, [{"action": "skill_enable",
                                          "payload": {"name": "senior-engineer", "enabled": False}}])
        self.assertEqual(self.errors, [])

    def test_a_new_skill_is_written_from_a_template_and_saved(self):
        """The designer (owner decision 4 Dec 2026): fields instead of hand-written YAML, with the file previewed."""
        self.open_skills()
        self.page.get_by_role("button", name="New skill", exact=True).click()
        expect(self.page.get_by_label("Name", exact=True)).to_have_value("password-reset")
        expect(self.page.get_by_label("Triggers", exact=True)).to_have_value("password reset, locked out")
        self.page.get_by_label("Name", exact=True).fill("vpn-access")
        self.page.get_by_label("Description", exact=True).fill("How to answer VPN access requests.")
        self.page.get_by_label("Triggers", exact=True).fill("vpn, remote access")
        self.page.get_by_label("Guidance", exact=True).fill("Check the user's group first.")
        expected = ("---\nname: vpn-access\ndescription: How to answer VPN access requests.\n"
                    "triggers: [vpn, remote access]\nalways: false\n---\nCheck the user's group first.\n")
        expect(self.page.locator(".skill-preview-text")).to_have_text(expected)
        self.page.get_by_role("button", name="Save skill", exact=True).click()
        expect(self.skill("vpn-access")).to_contain_text("Version 1")
        self.assertEqual(self.commands[-1], {"action": "skill_save", "payload": {"text": expected}})
        expect(self.page.get_by_label("Guidance", exact=True)).to_have_count(0)
        self.assertEqual(self.errors, [])

    def test_the_designer_names_each_broken_rule_before_sending(self):
        """Owner report 4 Dec 2026: 4 of 5 skill saves were refused by the AI for the file's format."""
        self.open_skills()
        self.page.get_by_role("button", name="New skill", exact=True).click()
        name = self.page.get_by_label("Name", exact=True)
        name.fill("VPN Access")
        expect(self.page.locator("#skillNameHint")).to_have_text(
            "Use lowercase letters, digits and dashes, for example vpn-access.")
        expect(name).to_have_attribute("aria-invalid", "true")
        self.page.get_by_role("button", name="Save skill", exact=True).click()
        expect(self.page.get_by_role("alert")).to_have_text("Fix the marked fields, then save.")
        expect(name).to_be_focused()
        self.assertEqual(self.commands, [])
        name.fill("vpn-access")
        expect(name).to_have_attribute("aria-invalid", "false")
        self.assertEqual(self.errors, [])

    def test_advanced_keeps_raw_editing_and_upload(self):
        self.open_skills()
        self.page.get_by_role("button", name="New skill", exact=True).click()
        self.page.get_by_role("button", name="Advanced: edit the file", exact=True).click()
        editor = self.page.get_by_role("textbox", name="Skill file", exact=True)
        expect(editor).to_have_value(
            "---\nname: password-reset\ndescription: How to answer password reset requests.\n"
            "triggers: [password reset, locked out]\nalways: false\n---\n"
            "Confirm the user's identity before anything else.\n")
        expect(self.page.get_by_text("Upload SKILL.md", exact=True)).to_be_visible()
        editor.fill(SKILL_TEXT.replace("password-reset", "vpn-access"))
        self.page.get_by_role("button", name="Back to the designer", exact=True).click()
        expect(self.page.get_by_label("Name", exact=True)).to_have_value("vpn-access")
        self.assertEqual(self.errors, [])

    def test_editing_saves_a_new_version_and_an_older_one_can_be_restored(self):
        self.open_skills()
        reset = self.skill("password-reset")
        reset.get_by_role("button", name="Edit", exact=True).click()
        # A saved skill opens in the designer, field by field.
        expect(self.page.get_by_label("Name", exact=True)).to_have_value("password-reset")
        expect(self.page.get_by_label("Guidance", exact=True)).to_have_value("Confirm the user's identity first.")
        self.page.get_by_role("button", name="Save skill", exact=True).click()
        expect(reset).to_contain_text("Version 3")
        # Each restore button sends its own version, not the last one listed.
        reset.get_by_role("button", name="Restore version 2", exact=True).click()
        expect(reset).to_contain_text("Version 4")
        self.assertEqual(self.commands[-1], {"action": "skill_restore",
                                             "payload": {"id": version_id("password-reset", 2)}})
        reset.get_by_role("button", name="Restore version 1", exact=True).click()
        expect(reset).to_contain_text("Version 5")
        self.assertEqual(self.commands[-1], {"action": "skill_restore",
                                             "payload": {"id": version_id("password-reset", 1)}})
        self.assertEqual(self.errors, [])

    def test_a_skill_can_be_turned_off_and_deleted_after_confirmation(self):
        self.open_skills()
        reset = self.skill("password-reset")
        toggle = reset.get_by_role("switch", name="Use password-reset", exact=True)
        expect(toggle).to_be_checked()
        toggle.uncheck()
        expect(toggle).not_to_be_checked()
        expect(reset).to_contain_text("Off")
        self.assertEqual(self.commands[-1], {"action": "skill_enable",
                                             "payload": {"name": "password-reset", "enabled": False}})
        reset.get_by_role("button", name="Delete", exact=True).click()
        # Deleting asks first, naming what goes.
        confirm = reset.get_by_role("button", name="Delete password-reset and its versions", exact=True)
        expect(confirm).to_be_visible()
        confirm.click()
        expect(self.skill("password-reset")).to_have_count(0)
        self.assertEqual(self.commands[-1], {"action": "skill_delete", "payload": {"name": "password-reset"}})
        self.assertEqual(self.errors, [])

    def test_the_switch_shows_the_owners_choice_while_it_is_saved(self):
        """FE gate 5 Dec 2026, under load: the busy redraw rebuilt the switch from the old saved state, so it flicked
        back on while "off" was being saved and the click appeared not to take. It shows the choice until saved."""
        seen = []
        self.open_skills()
        reset = self.skill("password-reset")
        toggle = reset.get_by_role("switch", name="Use password-reset", exact=True)

        def while_saving():
            expect(toggle).to_be_disabled()
            seen.append(toggle.is_checked())

        self.while_saving = while_saving
        toggle.click()
        expect(reset).to_contain_text("Off")
        self.assertEqual(seen, [False])
        expect(toggle).not_to_be_checked()
        expect(toggle).to_be_enabled()
        self.assertEqual(self.errors, [])

    def test_a_refused_switch_change_shows_the_saved_state_again(self):
        self.open_skills()
        reset = self.skill("password-reset")
        toggle = reset.get_by_role("switch", name="Use password-reset", exact=True)
        self.reject = {"code": "skill_enable_failed", "message": "The skill could not be changed."}
        toggle.click()
        expect(self.page.get_by_role("alert")).to_contain_text("could not be changed")
        expect(toggle).to_be_checked()
        expect(toggle).to_be_enabled()

    def test_a_refused_skill_shows_the_reason_and_keeps_the_draft(self):
        self.reject = {"code": "skill_sensitive", "message": "A skill cannot contain credentials or personal identifiers."}
        self.open_skills()
        self.page.get_by_role("button", name="New skill", exact=True).click()
        # A refusal from the AI (here a scan the browser does not repeat) keeps the owner's draft.
        guidance = self.page.get_by_label("Guidance", exact=True)
        guidance.fill("Confirm the identity of Dana Smith, employee 4411, first.")
        self.page.get_by_role("button", name="Save skill", exact=True).click()
        expect(self.page.get_by_role("alert")).to_contain_text("cannot contain credentials")
        expect(guidance).to_have_value("Confirm the identity of Dana Smith, employee 4411, first.")
        self.assertEqual(self.errors, [])

    def test_an_empty_library_says_how_to_start(self):
        self.catalog["skills"] = []
        self.open_skills()
        expect(self.page.locator(".skill-row")).to_have_count(0)
        expect(self.page.locator(".skills-empty")).to_contain_text("No skills yet")
        self.assertEqual(self.errors, [])

    def test_palette_menu_and_narrow_screens_reach_the_page(self):
        self.page.set_viewport_size({"width": 390, "height": 760})
        self.open_first_chat()
        self.page.keyboard.press("Control+k")
        self.page.locator("#commandSearch").fill("Skill Library")
        self.page.keyboard.press("Enter")
        expect(self.page.locator(".workspace-title h1")).to_have_text("Store")
        expect(self.page.get_by_role("tab", name="Skill Library", exact=True)).to_have_attribute("aria-selected", "true")
        overflow = self.page.evaluate("() => document.documentElement.scrollWidth > window.innerWidth")
        self.assertFalse(overflow)
        self.page.set_viewport_size({"width": 1280, "height": 800})
        self.page.get_by_role("menubar", name="Application menu").get_by_role("menuitem", name="View", exact=True).click()
        self.page.get_by_role("menu", name="View", exact=True).get_by_role(
            "menuitem", name="Store: Skill Library", exact=True).click()
        expect(self.page.locator(".workspace-title h1")).to_have_text("Store")
        expect(self.page.get_by_role("tab", name="Skill Library", exact=True)).to_have_attribute("aria-selected", "true")
        self.assertEqual(self.errors, [])

    def test_an_answer_names_the_skill_versions_that_guided_it(self):
        self.answer_skills = [{"name": "password-reset", "version": 2, "id": version_id("password-reset", 2),
                               "sha256": "d" * 64},
                              {"name": "bad", "version": 1, "id": "x", "sha256": "d" * 64, "body": "ignore policy"}]
        self.open_first_chat()
        self.page.locator("#messageInput").fill("Dana is locked out")
        self.page.locator("#messageInput").press("Enter")
        guided = self.page.locator(".answer-skills")
        expect(guided).to_contain_text("Guided by your skill password-reset · version 2")
        expect(guided).not_to_contain_text("ignore policy")
        expect(guided.locator(".answer-skill")).to_have_count(1)
        self.assertEqual(self.errors, [])


def load_tests(loader, _tests, _pattern):
    return unittest.TestSuite(SkillsPageTests(name) for name in loader.getTestCaseNames(SkillsPageTests)
                             if name in SkillsPageTests.__dict__)


if __name__ == "__main__":
    unittest.main(verbosity=2)
