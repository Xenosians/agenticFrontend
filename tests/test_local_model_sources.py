"""A local model from any source in the built UI (owner direction 6 Dec 2026: a local default "from the env or proxmox
virtualization or any platform").

The "Installed local model" type offers each source the server has: an installed model, a model from the operator's
model store (on the owner's machine the Proxmox store) and a folder the operator allows. A model server (Ollama,
LM Studio, vLLM, llama.cpp, one inside a Proxmox guest) is the direct API. Isolated HTTP fixtures; no model is loaded.

Run after rebuilding: python tests/test_local_model_sources.py
"""

import copy
import unittest
from urllib.parse import urlparse

from playwright.sync_api import expect

import test_chat_navigation as navigation
from test_connection_actions import CATALOG as ACTION_CATALOG


CATALOG = copy.deepcopy(ACTION_CATALOG)
CATALOG.update({
    "local_profiles": [{"id": "fixture-profile", "backend": "hf-causal"}],
    "local_sources": [{"id": "profile", "available": True},
                      {"id": "store", "available": True, "state": "ready"},
                      {"id": "folder", "available": True}],
    "store_models": [{"name": "Fixture-0.6B", "version": 3}, {"name": "profiles/fixture-trained", "version": 1}],
    "store_index": [
        {"name": "Fixture-0.6B", "kind": "model", "version": 3, "bytes": 1513975296, "base": None, "group": "",
         "loadable": True, "reason": None, "shared_with": None},
        {"name": "profiles/fixture-trained", "kind": "model", "version": 1, "bytes": 998244352, "base": None,
         "group": "profiles", "loadable": True, "reason": None, "shared_with": None},
        {"name": "runs/networking/networking-20261207T134240Z", "kind": "adapter", "version": 1, "bytes": 96468992,
         "base": "Fixture-Hub-3B", "group": "runs", "loadable": True, "reason": None, "shared_with": "hub-main"},
        {"name": "runs/access/access-1", "kind": "adapter", "version": 1, "bytes": 42000000, "base": None,
         "group": "runs", "loadable": False, "reason": "base_not_in_store", "shared_with": None},
        {"name": "probes/fixture-transfer", "kind": "other", "version": 1, "bytes": 12, "base": None,
         "group": "probes", "loadable": False, "reason": "not_a_model", "shared_with": None},
    ],
    "specialist_roles": [{"id": "networking-specialist", "description": "", "local_model": "fixture-local"}],
})


class LocalModelSourceTests(navigation.ChatNavigationTests):
    def setUp(self):
        self.catalog = copy.deepcopy(CATALOG)
        self.mutations = []
        super().setUp()

    def route(self, route):
        path = urlparse(route.request.url).path
        if path == "/api/v1/extensions":
            if route.request.method == "GET":
                route.fulfill(json=self.catalog)
            elif route.request.method == "POST":
                payload = route.request.post_data_json
                self.mutations.append(payload)
                body = payload["payload"]
                route.fulfill(status=201, json={"id": "saved-fixture", "kind": "model", "state": "ready",
                                              "name": body.get("name"), "backend": body.get("backend"),
                                              "model": body.get("model")})
            else:
                route.abort()
            return
        super().route(route)

    def open_local_form(self):
        self.open_first_chat()
        self.page.keyboard.press("Control+,")
        expect(self.page.get_by_role("heading", name="Available providers", exact=True)).to_be_visible()
        card = self.page.locator(".marketplace-card").first
        card.get_by_title("Configure provider", exact=True).click()
        self.page.get_by_placeholder("Connection name", exact=True).fill("Fixture local")
        self.page.get_by_label("Connection type", exact=True).select_option("local")

    def choose_store_model(self, name):
        self.page.get_by_label("Store model", exact=True).click()
        dialog = self.page.get_by_role("dialog", name="Choose a store model")
        expect(dialog).to_be_visible()
        dialog.get_by_label("Search the model store", exact=True).fill(name)
        dialog.locator(".store-picker-row", has_text=name).first.click()
        dialog.get_by_role("button", name="Choose", exact=True).click()
        expect(dialog).to_have_count(0)

    def save(self):
        with self.page.expect_response(lambda response: urlparse(response.url).path == "/api/v1/extensions"
                                       and response.request.method == "POST"):
            self.page.get_by_role("button", name="Save connection", exact=True).click()
        return self.mutations[-1]["payload"]

    def test_the_source_select_offers_what_the_server_has(self):
        self.open_local_form()
        source = self.page.get_by_label("Model source", exact=True)
        expect(source).to_be_visible()
        offered = source.locator("option").evaluate_all("nodes => nodes.map(node => node.value)")
        self.assertEqual(offered, ["profile", "store", "folder"])
        self.catalog["local_sources"] = [{"id": "profile", "available": True},
                                         {"id": "store", "available": False, "state": "not_configured"},
                                         {"id": "folder", "available": False}]
        self.page.reload()
        self.open_local_form()
        offered = self.page.get_by_label("Model source", exact=True).locator("option").evaluate_all(
            "nodes => nodes.map(node => node.value)")
        self.assertEqual(offered, ["profile"])
        self.assertEqual(self.errors, [])

    def test_an_installed_model_saves_as_before(self):
        self.open_local_form()
        self.page.get_by_label("Installed model", exact=True).select_option("fixture-profile")
        payload = self.save()
        self.assertEqual((payload["backend"], payload["model"]), ("local", "fixture-profile"))
        self.assertNotIn("source", payload)
        self.assertEqual(self.errors, [])

    def test_a_store_model_saves_its_name_and_version(self):
        self.open_local_form()
        self.page.get_by_label("Model source", exact=True).select_option("store")
        store_field = self.page.get_by_label("Store model", exact=True)
        expect(store_field).to_be_visible()
        expect(self.page.get_by_label("Installed model", exact=True)).to_have_count(0)
        self.choose_store_model("Fixture-0.6B")
        expect(store_field).to_contain_text("Fixture-0.6B")
        payload = self.save()
        self.assertEqual((payload["backend"], payload["source"], payload["model"], payload["store_version"]),
                         ("local", "store", "Fixture-0.6B", 3))
        self.assertEqual(self.errors, [])

    def test_a_folder_model_saves_its_path_and_a_missing_path_is_named_first(self):
        self.open_local_form()
        self.page.get_by_label("Model source", exact=True).select_option("folder")
        folder = self.page.get_by_label("Model folder on the AI server", exact=True)
        expect(folder).to_be_visible()
        self.page.get_by_role("button", name="Save connection", exact=True).click()
        expect(self.page.get_by_text("Enter the model folder's path on the AI server.", exact=True)).to_be_visible()
        expect(folder).to_have_attribute("aria-invalid", "true")
        self.assertEqual(self.mutations, [])
        folder.fill("/srv/models/fixture")
        payload = self.save()
        self.assertEqual((payload["backend"], payload["source"], payload["model"]),
                         ("local", "folder", "/srv/models/fixture"))
        self.assertNotIn("store_version", payload)
        self.assertEqual(self.errors, [])

    def test_an_unreachable_store_says_so_instead_of_an_empty_list(self):
        """Live 8 Dec 2026: the store's VM was off, the catalog said state "unavailable" with no models, and the
        form showed an empty "Store model" list with no reason."""
        self.catalog["local_sources"][1]["state"] = "unavailable"
        self.catalog["store_models"] = []
        self.catalog["store_index"] = []
        self.open_local_form()
        self.page.get_by_label("Model source", exact=True).select_option("store")
        expect(self.page.get_by_text("The model store is not reachable right now, so no store models are listed. "
                                     "Try again when it is back.", exact=True)).to_be_visible()
        self.assertEqual(self.errors, [])

    def test_a_reachable_store_with_models_shows_no_notice(self):
        self.open_local_form()
        self.page.get_by_label("Model source", exact=True).select_option("store")
        expect(self.page.get_by_label("Store model", exact=True)).to_be_visible()
        expect(self.page.get_by_text("The model store is not reachable right now", exact=False)).to_have_count(0)
        self.assertEqual(self.errors, [])

    def test_a_refused_source_is_shown_at_the_source_field(self):
        def refuse(route):
            if urlparse(route.request.url).path == "/api/v1/extensions" and route.request.method == "POST":
                self.mutations.append(route.request.post_data_json)
                route.fulfill(status=422, json={"error": "extension_request_rejected", "detail": {
                    "code": "model_store_not_configured", "field": "source",
                    "message": "This server has no model store."}})
                return
            self.route(route)
        self.page.unroute("**/*")
        self.page.route("**/*", refuse)
        self.open_local_form()
        self.page.get_by_label("Model source", exact=True).select_option("store")
        self.choose_store_model("Fixture-0.6B")
        self.page.get_by_role("button", name="Save connection", exact=True).click()
        expect(self.page.get_by_text("This server has no model store.", exact=True)).to_be_visible()
        expect(self.page.get_by_label("Model source", exact=True)).to_have_attribute("aria-invalid", "true")
        self.assertEqual(self.errors, [])


    def test_the_store_picker_searches_every_entry_and_closes_without_choosing(self):
        """Owner direction 8 Dec 2026: the store's many models in a searchable table in a dialog, not a dropdown,
        with the action at the top right and a close button."""
        self.open_local_form()
        self.page.get_by_label("Model source", exact=True).select_option("store")
        opener = self.page.get_by_label("Store model", exact=True)
        opener.click()
        dialog = self.page.get_by_role("dialog", name="Choose a store model")
        expect(dialog).to_be_visible()
        search = dialog.get_by_label("Search the model store", exact=True)
        expect(search).to_be_focused()
        rows = dialog.locator(".store-picker-row")
        expect(rows).to_have_count(5)
        # What loads comes first; what cannot load says why and cannot be chosen.
        expect(rows.first).to_contain_text("Fixture-0.6B")
        blocked = dialog.locator(".store-picker-row", has_text="runs/access/access-1")
        expect(blocked).to_have_attribute("aria-disabled", "true")
        expect(blocked).to_contain_text("Its base model is not in the store")
        # Names in the description keep their hyphens together (U+2011, a non-breaking hyphen).
        expect(dialog.locator(".store-picker-row", has_text="networking-20261207T134240Z")).to_contain_text(
            "Adapter on Fixture\u2011Hub\u20113B · shares the loaded hub\u2011main")
        search.fill("networking adapter")
        expect(rows).to_have_count(1)
        search.fill("no such model")
        expect(dialog.get_by_text('Nothing in the store matches "no such model".', exact=True)).to_be_visible()
        search.fill("")
        dialog.get_by_label("Only what loads here", exact=True).check()
        expect(rows).to_have_count(3)
        # The top-right action waits for a choice; Close and Escape leave the field as it was.
        expect(dialog.get_by_role("button", name="Choose", exact=True)).to_be_disabled()
        dialog.get_by_role("button", name="Close", exact=True).click()
        expect(dialog).to_have_count(0)
        expect(opener).to_be_focused()
        expect(opener).to_contain_text("Choose a store model")
        opener.click()
        expect(dialog).to_be_visible()
        self.page.keyboard.press("Escape")
        expect(dialog).to_have_count(0)
        # Escape closed only the dialog, not the settings page behind it.
        expect(self.page.get_by_label("Store model", exact=True)).to_be_visible()
        self.assertEqual(self.mutations, [])
        self.assertEqual(self.errors, [])

    def test_a_store_adapter_saves_its_name_and_version_like_a_model(self):
        self.open_local_form()
        self.page.get_by_label("Model source", exact=True).select_option("store")
        self.choose_store_model("networking-20261207T134240Z")
        payload = self.save()
        self.assertEqual((payload["source"], payload["model"], payload["store_version"]),
                         ("store", "runs/networking/networking-20261207T134240Z", 1))
        self.assertEqual(self.errors, [])

    def test_a_specialist_gets_a_store_model_from_the_picker(self):
        """Per-agent choice from the whole store (owner, 8 Dec 2026)."""
        self.open_first_chat()
        self.page.keyboard.press("Control+,")
        self.page.locator(".plugin-tabs").get_by_role("button", name="Personal", exact=True).click()
        self.page.get_by_role("button", name="Choose a store model for Networking", exact=True).click()
        dialog = self.page.get_by_role("dialog", name="Model for Networking")
        expect(dialog).to_be_visible()
        dialog.get_by_label("Search the model store", exact=True).fill("networking")
        row = dialog.locator(".store-picker-row", has_text="networking-20261207T134240Z")
        row.click()
        with self.page.expect_response(lambda response: urlparse(response.url).path == "/api/v1/extensions"
                                       and response.request.method == "POST"):
            dialog.get_by_role("button", name="Use for Networking", exact=True).click()
        self.assertEqual(self.mutations[-1], {"action": "assign_role", "payload": {
            "role": "networking-specialist", "store_model": "runs/networking/networking-20261207T134240Z"}})
        expect(dialog).to_have_count(0)
        # A server without the store index cannot assign a store model in one step: no button is offered.
        del self.catalog["store_index"]
        self.page.reload()
        self.open_first_chat()
        self.page.keyboard.press("Control+,")
        self.page.locator(".plugin-tabs").get_by_role("button", name="Personal", exact=True).click()
        expect(self.page.locator(".plugin-role-row")).to_have_count(1)
        expect(self.page.get_by_role("button", name="Choose a store model for Networking", exact=True)).to_have_count(0)
        self.assertEqual(self.errors, [])


def load_tests(loader, _tests, _pattern):
    return unittest.TestSuite(LocalModelSourceTests(name) for name in (
        "test_the_source_select_offers_what_the_server_has",
        "test_an_installed_model_saves_as_before",
        "test_a_store_model_saves_its_name_and_version",
        "test_a_folder_model_saves_its_path_and_a_missing_path_is_named_first",
        "test_a_refused_source_is_shown_at_the_source_field",
        "test_an_unreachable_store_says_so_instead_of_an_empty_list",
        "test_a_reachable_store_with_models_shows_no_notice",
        "test_the_store_picker_searches_every_entry_and_closes_without_choosing",
        "test_a_store_adapter_saves_its_name_and_version_like_a_model",
        "test_a_specialist_gets_a_store_model_from_the_picker",
    ))


if __name__ == "__main__":
    unittest.main()
