"""Exact connection-row actions in the built UI, using isolated HTTP fixtures.

Run after rebuilding: python tests/test_connection_actions.py
No deployment service, credentials, provider or model is used.
"""

import copy
import unittest
from urllib.parse import urlparse

from playwright.sync_api import expect

import test_chat_navigation as navigation


PROVIDERS = [
    {"id": "fixture-alpha", "name": "First fixture provider", "backend": "http",
     "url": "https://first.example.test/v1", "recommended_model": "first-model",
     "requires_api_key": True, "description": "First isolated provider."},
    {"id": "fixture-omega", "name": "Last fixture provider", "backend": "http",
     "url": "https://last.example.test/v1", "recommended_model": "last-model",
     "requires_api_key": True, "description": "Last isolated provider."},
]

CATALOG = {
    "schema": "extension-catalog.v1",
    "resources": [
        {"id": "first-resource", "kind": "model", "name": "First fixture model",
         "backend": "local", "model": "fixture-model", "state": "ready"},
        {"id": "middle-resource", "kind": "model", "name": "Middle fixture model",
         "backend": "local", "model": "fixture-middle", "state": "ready"},
        {"id": "last-resource", "kind": "dataset", "name": "Last fixture dataset",
         "purpose": "rag", "state": "ready", "source": "fixture", "license": "internal"},
    ],
    "selected": {"model_id": None, "dataset_id": None}, "role_assignments": {},
    "local_profiles": [], "specialist_roles": [], "provider_presets": PROVIDERS,
    "connection_presets": [], "harnesses": [], "connections": [], "capabilities": [],
    "inference_option_support": [],
}


class ConnectionActionTests(navigation.ChatNavigationTests):
    def setUp(self):
        self.catalog = copy.deepcopy(CATALOG)
        self.connection_mutations = []
        super().setUp()

    def route(self, route):
        path = urlparse(route.request.url).path
        if path == "/api/v1/extensions":
            if route.request.method == "GET":
                route.fulfill(json=self.catalog)
            elif route.request.method == "POST":
                payload = route.request.post_data_json
                self.connection_mutations.append(payload)
                resource = {field: payload["payload"][field]
                            for field in ("name", "backend", "model", "url")}
                route.fulfill(status=201, json={"id": "saved-fixture-model", "kind": "model",
                                              "state": "ready", **resource})
            else:
                route.abort()
            return
        super().route(route)

    def open_connections(self):
        self.open_first_chat()
        self.page.keyboard.press("Control+,")
        expect(self.page.get_by_role("heading", name="Available providers", exact=True)).to_be_visible()

    def test_installed_rows_open_the_category_of_the_clicked_resource(self):
        for name, category in (("First fixture model", "Personal"),
                               ("Last fixture dataset", "Data & automation")):
            with self.subTest(resource=name):
                self.open_connections()
                self.page.locator(".plugin-installed .installed-item").filter(has_text=name).click()
                expect(self.page.get_by_role("heading", name=category, exact=True)).to_be_visible()
                self.assertEqual(self.connection_mutations, [])
                self.assertEqual(self.errors, [])

    def test_provider_rows_save_the_clicked_endpoint_model_and_name(self):
        for provider in PROVIDERS:
            with self.subTest(provider=provider["id"]):
                self.open_connections()
                self.connection_mutations.clear()
                card = self.page.locator(".marketplace-card").filter(has_text=provider["name"])
                card.get_by_title("Configure provider", exact=True).click()
                expect(self.page.get_by_placeholder("Connection name", exact=True)).to_have_value(provider["name"])
                expect(self.page.get_by_placeholder("Provider model identifier", exact=True)).to_have_value(provider["recommended_model"])
                expect(self.page.get_by_placeholder("https://provider.example/v1", exact=True)).to_have_value(provider["url"])
                self.page.locator('input[type="password"]').fill("fixture-only-key")
                with self.page.expect_response(lambda response:
                        urlparse(response.url).path == "/api/v1/extensions"
                        and response.request.method == "POST"):
                    self.page.get_by_role("button", name="Save connection", exact=True).click()
                self.assertEqual(len(self.connection_mutations), 1)
                mutation = self.connection_mutations[0]
                self.assertEqual(mutation["action"], "model")
                for field, expected in {"name": provider["name"], "backend": provider["backend"],
                                        "model": provider["recommended_model"], "url": provider["url"],
                                        "api_key": "fixture-only-key"}.items():
                    self.assertEqual(mutation["payload"][field], expected)
                self.assertEqual(self.errors, [])

    def test_answer_settings_are_saved_with_a_new_connection(self):
        provider = PROVIDERS[0]
        self.open_connections()
        card = self.page.locator(".marketplace-card").filter(has_text=provider["name"])
        card.get_by_title("Configure provider", exact=True).click()
        self.page.locator('input[type="password"]').fill("fixture-only-key")
        settings = self.page.locator(".connection-advanced")
        expect(settings).not_to_have_attribute("open", "")
        settings.get_by_role("button", name="Answer and request settings", exact=True).click()
        self.page.get_by_label("Instructions for answers", exact=True).fill("  Answer in Bahasa Indonesia.  ")
        self.page.get_by_label("Answer length (tokens)", exact=True).fill("600")
        self.page.get_by_label("Request timeout (seconds)", exact=True).fill("45")
        self.page.get_by_label("Retries when the provider is busy", exact=True).fill("2")
        with self.page.expect_response(lambda response:
                urlparse(response.url).path == "/api/v1/extensions"
                and response.request.method == "POST"):
            self.page.get_by_role("button", name="Save connection", exact=True).click()
        payload = self.connection_mutations[-1]["payload"]
        self.assertEqual(payload["custom_instructions"], "Answer in Bahasa Indonesia.")
        self.assertEqual(payload["answer_max_tokens"], 600)
        self.assertEqual(payload["request_timeout_seconds"], 45)
        self.assertEqual(payload["retry_attempts"], 2)
        self.assertNotIn("retry_wait_seconds", payload)
        overflow = self.page.evaluate("() => document.documentElement.scrollWidth > window.innerWidth")
        self.assertFalse(overflow)
        self.assertEqual(self.errors, [])

    def test_a_new_connection_keeps_reference_data_here_until_its_owner_allows_it(self):
        """Owner, 29 Dec 2026: "keep my dataset passages on my own machines"."""
        self.catalog["reference_passage_options"] = {"default": "keep_local", "choices": [
            {"id": "keep_local", "label": "Keep them on this machine"},
            {"id": "send", "label": "This connection may receive them"}]}
        for choice, hint in ((None, "never sends them to this provider"),
                             ("send", "go to this provider with your question")):
            with self.subTest(choice=choice):
                self.open_connections()
                card = self.page.locator(".marketplace-card").filter(has_text=PROVIDERS[0]["name"])
                card.get_by_title("Configure provider", exact=True).click()
                self.page.locator('input[type="password"]').fill("fixture-only-key")
                field = self.page.get_by_label("Your reference data", exact=True)
                expect(field).to_have_value("keep_local")
                if choice:
                    field.select_option(choice)
                expect(self.page.get_by_text(hint)).to_be_visible()
                with self.page.expect_response(lambda response:
                        urlparse(response.url).path == "/api/v1/extensions"
                        and response.request.method == "POST"):
                    self.page.get_by_role("button", name="Save connection", exact=True).click()
                saved = self.connection_mutations[-1]["payload"]
                self.assertEqual(saved.get("reference_passages", "keep_local"), choice or "keep_local")
                self.assertEqual(self.errors, [])

    def test_a_server_without_the_reference_data_setting_is_never_sent_one(self):
        self.open_connections()
        card = self.page.locator(".marketplace-card").filter(has_text=PROVIDERS[0]["name"])
        card.get_by_title("Configure provider", exact=True).click()
        self.page.locator('input[type="password"]').fill("fixture-only-key")
        expect(self.page.get_by_label("Your reference data", exact=True)).to_have_count(0)
        with self.page.expect_response(lambda response:
                urlparse(response.url).path == "/api/v1/extensions"
                and response.request.method == "POST"):
            self.page.get_by_role("button", name="Save connection", exact=True).click()
        self.assertNotIn("reference_passages", self.connection_mutations[-1]["payload"])

    def test_out_of_range_settings_are_refused_without_a_request(self):
        provider = PROVIDERS[0]
        self.open_connections()
        card = self.page.locator(".marketplace-card").filter(has_text=provider["name"])
        card.get_by_title("Configure provider", exact=True).click()
        self.page.locator('input[type="password"]').fill("fixture-only-key")
        self.page.get_by_role("button", name="Answer and request settings", exact=True).click()
        self.page.get_by_label("Retries when the provider is busy", exact=True).fill("9")
        self.page.get_by_role("button", name="Save connection", exact=True).click()
        # The refusal names the setting to fix (owner report 4 Dec 2026), not a generic sentence.
        expect(self.page.get_by_text("Retries must be a whole number from 0 to 3.")).to_be_visible()
        self.assertEqual(self.connection_mutations, [])
        self.assertEqual(self.errors, [])

    def test_a_harness_model_without_provider_is_named_before_any_request(self):
        """Owner report 4 Dec 2026: OpenCode with model 'iceman-contributor-free' was sent three times and refused
        each time with a generic sentence. The form now names the model field and shows the provider/model form."""
        self.catalog["harnesses"] = [{"id": "opencode", "available": True}]
        self.open_connections()
        provider = PROVIDERS[0]
        card = self.page.locator(".marketplace-card").filter(has_text=provider["name"])
        card.get_by_title("Configure provider", exact=True).click()
        self.page.get_by_label("Connection type", exact=True).select_option("opencode")
        model = self.page.locator("#connectionModel")
        model.fill("iceman-contributor-free")
        self.page.locator('input[type="password"]').fill("fixture-only-key")
        self.page.get_by_role("button", name="Save connection", exact=True).click()
        expect(self.page.get_by_text("OpenCode and Pi need the model as provider/model, for example "
                                     "openrouter/openrouter/free.")).to_be_visible()
        expect(model).to_have_attribute("aria-invalid", "true")
        self.assertEqual(self.connection_mutations, [])
        model.fill("openrouter/openrouter/free")
        expect(model).to_have_attribute("aria-invalid", "false")
        self.assertEqual(self.errors, [])

    def test_a_refusal_from_the_server_is_shown_at_the_field_it_names(self):
        def refuse(route):
            if urlparse(route.request.url).path == "/api/v1/extensions" and route.request.method == "POST":
                self.connection_mutations.append(route.request.post_data_json)
                route.fulfill(status=422, json={"error": "extension_request_rejected", "detail": {
                    "code": "model_harness_identifier", "field": "model",
                    "message": "OpenCode and Pi need the model as provider/model."}})
                return
            self.route(route)
        self.page.unroute("**/*")
        self.page.route("**/*", refuse)
        self.open_connections()
        provider = PROVIDERS[0]
        card = self.page.locator(".marketplace-card").filter(has_text=provider["name"])
        card.get_by_title("Configure provider", exact=True).click()
        self.page.locator('input[type="password"]').fill("fixture-only-key")
        self.page.get_by_role("button", name="Save connection", exact=True).click()
        expect(self.page.get_by_text("OpenCode and Pi need the model as provider/model.", exact=True)).to_be_visible()
        expect(self.page.locator("#connectionModel")).to_have_attribute("aria-invalid", "true")
        self.assertEqual(len(self.connection_mutations), 1)
        self.assertEqual(self.errors, [])


def load_tests(loader, _tests, _pattern):
    # Reuse the fixture lifecycle without rerunning its separate regression suite.
    return unittest.TestSuite(ConnectionActionTests(name) for name in (
        "test_installed_rows_open_the_category_of_the_clicked_resource",
        "test_provider_rows_save_the_clicked_endpoint_model_and_name",
        "test_answer_settings_are_saved_with_a_new_connection",
        "test_out_of_range_settings_are_refused_without_a_request",
        "test_a_harness_model_without_provider_is_named_before_any_request",
        "test_a_refusal_from_the_server_is_shown_at_the_field_it_names",
    ))


if __name__ == "__main__":
    unittest.main(verbosity=2)
