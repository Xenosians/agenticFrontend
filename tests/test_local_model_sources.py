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
        store_select = self.page.get_by_label("Store model", exact=True)
        expect(store_select).to_be_visible()
        expect(self.page.get_by_label("Installed model", exact=True)).to_have_count(0)
        store_select.select_option("Fixture-0.6B")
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
        self.page.get_by_label("Store model", exact=True).select_option("Fixture-0.6B")
        self.page.get_by_role("button", name="Save connection", exact=True).click()
        expect(self.page.get_by_text("This server has no model store.", exact=True)).to_be_visible()
        expect(self.page.get_by_label("Model source", exact=True)).to_have_attribute("aria-invalid", "true")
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
    ))


if __name__ == "__main__":
    unittest.main()
