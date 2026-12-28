"""The Run graph dashboard (owner, 28 Dec 2026: "the graph ... is another dashboard, open telemetry too like combined
those two"): what Janus did for each request, step by step and why, and its OpenTelemetry download.

Isolated HTTP fixtures only, in the shape services/run_graph.py read_traces() answers; no account, job, tool or model.
Run after rebuilding: python tests/test_run_graph_dashboard.py
"""
import json
import unittest
from pathlib import Path
from urllib.parse import parse_qs, urlparse

from playwright.sync_api import expect
import test_chat_navigation as navigation
import test_design_system as design
import test_plain_language as plain
from test_statusbar import CONTRAST

NODES = ("request", "calculator", "selector", "router", "repair", "target_resolution", "specialist", "semantic_guard",
         "gateway", "approval", "tool", "synthesis", "answer")
EDGES = ("request>calculator request>selector request>router calculator>answer calculator>selector calculator>router "
         "selector>router router>repair router>target_resolution router>synthesis router>answer "
         "repair>target_resolution repair>synthesis repair>answer target_resolution>specialist "
         "target_resolution>synthesis specialist>semantic_guard specialist>synthesis semantic_guard>gateway "
         "semantic_guard>synthesis gateway>approval gateway>tool gateway>synthesis approval>tool approval>answer "
         "tool>synthesis tool>answer synthesis>answer").split()
CHANGE, TALK = "a" * 32, "b" * 32


def edges(*pairs):
    return [dict(zip(("source", "target"), pair.split(">"))) for pair in pairs]


def step(node, identity, started, parent="root", **fields):
    return {"node": node, "span_id": identity, "parent_id": parent, "started_ms": started, "duration_ms": None, **fields}


def run(job, status, steps, taken, **fields):
    return {"schema": "janus-run-trace.v1", "job_id": job, "attempt": 1, "status": status, "trace_id": job[::-1],
            "root_span_id": "root", "started_at": "2026-12-28T16:58:12Z", "started_unix_ms": 1798477092999,
            "duration_ms": 4000.0, "truncated": False, "spans": steps, "edges": edges(*taken), "continuations": [],
            **fields}


def proposed_change():
    return run(CHANGE, "approval_required", [
        step("request", "s1", 0.0), step("calculator", "s2", 1.0, outcome="not_a_calculation"),
        step("selector", "s3", 2.0, candidates=1, capabilities=2, fallback=False),
        step("router", "s4", 3.0, duration_ms=1500.0, model="cc/claude-sonnet-5-5", provider="anthropic",
             outcome="success", input_tokens=2100, output_tokens=180),
        step("target_resolution", "s5", 1510.0, duration_ms=90.0, outcome="resolved"),
        step("specialist", "s6", 1600.0, duration_ms=1400.0, agent="proxmox-specialist", tool="proxmox_guest_start",
             status="approval_required"),
        step("specialist", "s7", 1601.0, parent="s6", duration_ms=1200.0, agent="proxmox-specialist",
             model="own-model", provider="custom", outcome="success", input_tokens=900, estimated=True),
        step("semantic_guard", "s8", 2900.0, parent="s6", tool="proxmox_guest_start", status="allowed",
             decision="allowed_exact"),
        step("gateway", "s9", 2950.0, parent="s6", duration_ms=40.0, tool="proxmox_guest_start",
             status="approval_required", approval_required=True, approval_id="1a2b3c4d"),
        step("synthesis", "s10", 3010.0, duration_ms=900.0, status="approval_required"),
        step("answer", "s11", 3990.0, status="approval_required")],
        ["request>calculator", "calculator>selector", "selector>router", "router>target_resolution",
         "target_resolution>specialist", "specialist>semantic_guard", "semantic_guard>gateway", "gateway>approval",
         "gateway>synthesis", "synthesis>answer"])


def approved_change():
    row = proposed_change()
    row["edges"] += edges("approval>tool", "tool>answer")
    row["continuations"] = [{
        "schema": "janus-run-trace-continuation.v1", "job_id": CHANGE, "attempt": 1, "trace_id": row["trace_id"],
        "parent_span_id": "s9", "status": "succeeded", "started_at": "2026-12-28T17:20:00Z",
        "started_unix_ms": 1798478400000, "duration_ms": 2100.0, "truncated": False,
        "spans": [step("approval", "c1", 0.0, parent="s9", tool="proxmox_guest_start", status="approved"),
                  step("tool", "c2", 5.0, parent="s9", duration_ms=2000.0, tool="proxmox_guest_start",
                       status="success"),
                  step("answer", "c3", 2090.0, parent="s9", status="succeeded")]}]
    return row


def conversation(status="success", steps=2):
    spans = [step("request", "t1", 0.0), step("router", "t2", 2.0, duration_ms=800.0, model="own-model",
                                              outcome="success", input_tokens=500, output_tokens=20),
             step("synthesis", "t3", 810.0, duration_ms=700.0, outcome="conversation"),
             step("answer", "t4", 1520.0, status="success")]
    return run(TALK, status, spans[:steps], ["request>router", "router>synthesis", "synthesis>answer"][:steps - 1],
               duration_ms=1600.0)


class RunGraphDashboardTests(unittest.TestCase):
    setUpClass = navigation.ChatNavigationTests.__dict__["setUpClass"]
    tearDownClass = navigation.ChatNavigationTests.__dict__["tearDownClass"]
    tearDown = navigation.ChatNavigationTests.tearDown
    route_intent = navigation.ChatNavigationTests.route_intent

    def setUp(self):
        self.body = {"enabled": True, "traces": [approved_change(), conversation(steps=4)]}
        self.runs_status = self.graph_status = self.export_status = 200
        self.reads, self.exports, self.held = [], [], []
        self.hold = self.signed_out = False
        navigation.ChatNavigationTests.setUp(self)
        self.page.set_default_timeout(5000)

    def route(self, route):
        url = urlparse(route.request.url)
        if url.path == "/api/v1/auth/logout":
            self.signed_out = True
            route.fulfill(json={"status": "logged_out"})
            return
        if url.path == "/api/v1/auth/login":
            self.signed_out = False
            route.fulfill(json={"user": {"user_id": "second-owner", "email": "second@example.test",
                                         "display_name": "Second Owner", "role": "user"},
                                "session_id": "second-session", "csrf_token": "second-csrf"})
            return
        if url.path == "/api/v1/auth/me" and self.signed_out:
            route.fulfill(status=401, json={"error": "unauthenticated"})
            return
        if route.request.url.startswith(self.base + "/api/v1/run-graph"):
            self.assertEqual(route.request.method, "GET")
            if url.path.endswith("/traces"):
                self.reads.append(parse_qs(url.query))
                if self.hold:
                    self.held.append(route)
                    return
                status, body = self.runs_status, self.body
            elif url.path.endswith("/otlp"):
                self.exports.append(parse_qs(url.query))
                status, body = self.export_status, {"resourceSpans": [{"scopeSpans": [{"spans": []}]}]}
            else:
                status, body = self.graph_status, {"schema": "janus-run-graph.v1", "nodes": [], "edges": edges(*EDGES)}
            route.fulfill(status=status, json=body if status == 200 else {"error": "run_graph_unavailable"})
            return
        navigation.ChatNavigationTests.route(self, route)

    def open(self):
        self.page.goto(self.base + "/")
        expect(self.page.get_by_text("First chat history", exact=True)).to_be_visible()
        self.open_from_dashboards()

    def open_from_dashboards(self):
        self.page.get_by_role("button", name="Add a dashboard", exact=True).click()
        self.page.get_by_role("dialog", name="Dashboards", exact=True).get_by_role(
            "button", name="Run graph", exact=True).click()
        expect(self.page.locator(".workspace-title h1")).to_have_text("Run graph")

    def node(self, name):
        return self.page.locator(f'.run-node[data-node="{name}"]')

    def test_the_newest_run_is_drawn_with_what_it_used(self):
        self.open()
        expect(self.page.locator(".run-row")).to_have_count(2)
        expect(self.page.locator(".run-row").first).to_have_attribute("aria-current", "true")
        expect(self.page.locator(".run-heading h3")).to_have_text("proxmox_guest_start")
        expect(self.page.locator(".run-heading .capability-badge")).to_have_text("Completed")
        expect(self.page.locator(".run-heading")).to_contain_text("4.00 s · tokens in about 3000, out 180")
        expect(self.page.locator(".run-node")).to_have_count(len(NODES))
        states = {"repair": "idle", "calculator": "skipped"}
        for name in NODES:
            expect(self.node(name)).to_have_attribute("data-state", states.get(name, "used"))
        expect(self.node("calculator")).to_contain_text("Not needed")
        expect(self.node("router")).to_contain_text("Hub routing")
        expect(self.node("router")).to_contain_text("1.50 s")
        expect(self.node("specialist")).to_contain_text("1.40 s")
        expect(self.node("repair")).to_contain_text("Not used")
        # Every way a run can go is drawn; the ones this run took stand out.
        expect(self.page.locator(".run-edge")).to_have_count(len(EDGES))
        expect(self.page.locator(".run-edge.taken")).to_have_count(12)
        # Only this session's runs were asked for: the account is never named in the request.
        self.assertEqual(self.reads, [{"limit": ["20"]}])
        self.assertEqual(self.errors, [])

    def test_the_owners_later_decision_is_part_of_the_run(self):
        self.open()
        parts = self.page.locator(".run-part")
        expect(parts).to_have_count(2)
        expect(parts.first.locator(".run-line")).to_have_count(11)
        expect(parts.last).to_contain_text("Your decision")
        expect(parts.last.locator(".run-line")).to_have_count(3)
        expect(parts.last.locator(".run-line").nth(0)).to_contain_text("You approved proxmox_guest_start")
        expect(parts.last.locator(".run-line").nth(1)).to_contain_text("proxmox_guest_start succeeded")

    def test_a_proposed_change_without_a_decision_says_so(self):
        self.body["traces"][0] = proposed_change()
        self.open()
        expect(self.page.locator(".run-heading .capability-badge")).to_have_text("Asked for approval")
        expect(self.node("approval")).to_have_attribute("data-state", "waiting")
        expect(self.node("approval")).to_contain_text("No decision")
        expect(self.page.locator(".run-part")).to_have_count(1)

    def test_a_rejected_change_reads_as_your_decision(self):
        row = approved_change()
        row["edges"] = proposed_change()["edges"] + edges("approval>answer")
        row["continuations"][0].update(status="rejected", spans=[
            step("approval", "c1", 0.0, parent="s9", tool="proxmox_guest_start", status="rejected"),
            step("answer", "c2", 1.0, parent="s9", status="rejected")])
        self.body["traces"][0] = row
        self.open()
        expect(self.page.locator(".run-heading .capability-badge")).to_have_text("Rejected")
        expect(self.node("approval")).to_have_attribute("data-state", "rejected")
        expect(self.node("approval")).to_contain_text("Rejected")
        expect(self.node("approval")).to_have_css("border-top-width", "2px")
        expect(self.node("tool")).to_contain_text("Not used")
        expect(self.page.locator(".run-part").last).to_contain_text("You rejected proxmox_guest_start")

    def test_a_node_says_what_it_is_for_and_marks_its_steps(self):
        self.open()
        self.node("specialist").click()
        expect(self.node("specialist")).to_have_attribute("aria-pressed", "true")
        expect(self.page.locator(".run-about")).to_contain_text("A specialist model proposes one action.")
        expect(self.page.locator(".run-line.marked")).to_have_count(2)
        self.node("repair").click()
        expect(self.page.locator(".run-about")).to_contain_text("This run did not use it.")
        expect(self.page.locator(".run-line.marked")).to_have_count(0)
        # The ways into and out of the chosen node stand out: from the plan, and to the four places it can lead.
        expect(self.page.locator(".run-edge.near")).to_have_count(4)
        self.node("repair").click()
        expect(self.node("repair")).to_have_attribute("aria-pressed", "false")
        self.assertEqual(len(self.reads), 1)

    def test_a_step_opens_its_recorded_facts(self):
        self.open()
        line = self.page.locator(".run-line").nth(3)
        expect(line).to_contain_text("Planned the work")
        button = line.get_by_role("button")
        expect(button).to_have_attribute("aria-expanded", "false")
        button.focus()
        self.page.keyboard.press("Enter")
        expect(button).to_have_attribute("aria-expanded", "true")
        facts = line.locator(".run-facts")
        for name, value in (("Model", "cc/claude-sonnet-5-5"), ("Provider", "anthropic"), ("Tokens in", "2100"),
                            ("Tokens out", "180"), ("Took", "1.50 s")):
            expect(facts.locator("div", has=self.page.get_by_text(name, exact=True))).to_contain_text(value)
        # The model call inside the specialist's step is its own line, and an estimate is called one.
        inner = self.page.locator(".run-line").nth(6)
        expect(inner).to_have_attribute("data-depth", "1")
        inner.get_by_role("button").click()
        expect(inner.locator(".run-facts")).to_contain_text("900 (estimate)")
        expect(inner.locator(".run-facts")).to_contain_text("not reported")
        expect(line.locator(".run-facts")).to_have_count(0)

    def test_choosing_another_run_draws_that_one(self):
        self.open()
        self.node("specialist").click()
        self.page.locator(".run-row").nth(1).click()
        expect(self.page.locator(".run-row").nth(1)).to_have_attribute("aria-current", "true")
        expect(self.page.locator(".run-heading h3")).to_have_text("Answered directly")
        expect(self.node("specialist")).to_have_attribute("data-state", "idle")
        expect(self.node("specialist")).to_have_attribute("aria-pressed", "false")
        expect(self.page.locator(".run-edge.taken")).to_have_count(3)
        expect(self.page.locator(".run-line")).to_have_count(4)
        self.assertEqual(len(self.reads), 1)

    def test_a_run_downloads_as_opentelemetry_data(self):
        self.open()
        with self.page.expect_download() as info:
            self.page.get_by_role("button", name="Download OpenTelemetry data", exact=True).click()
        self.assertEqual(info.value.suggested_filename, f"janus-run-{CHANGE}.otlp.json")
        self.assertIn("resourceSpans", json.loads(Path(info.value.path()).read_text()))
        self.assertEqual(self.exports, [{"job_id": [CHANGE]}])
        self.export_status = 503
        self.page.get_by_role("button", name="Download OpenTelemetry data", exact=True).click()
        expect(self.page.get_by_role("alert")).to_contain_text("could not be downloaded")
        expect(self.page.locator(".run-node")).to_have_count(len(NODES))

    def test_a_running_request_is_followed_until_it_ends(self):
        self.page.clock.install()
        self.body["traces"] = [conversation("running", steps=2)]
        self.open()
        expect(self.page.locator(".run-heading .capability-badge")).to_have_text("Running")
        # Following it is quiet: the Refresh button does not change under the pointer.
        self.hold = True
        self.page.clock.run_for(3500)
        expect(self.page.get_by_role("button", name="Refresh runs", exact=True)).to_have_text("Refresh")
        navigation.wait_for_count(self.page, self.held, 1)
        self.hold = False
        self.held.pop().fulfill(json={"enabled": True, "traces": [conversation(steps=4)]})
        expect(self.page.locator(".run-heading .capability-badge")).to_have_text("Completed")
        expect(self.page.locator(".run-line")).to_have_count(4)
        reads = len(self.reads)
        self.page.clock.run_for(20_000)
        self.assertEqual(len(self.reads), reads)

    def test_recording_off_nothing_recorded_and_unreachable_each_say_so(self):
        self.body = {"enabled": False, "traces": []}
        self.open()
        panel = self.page.locator(".run-graph-panel")
        expect(panel).to_contain_text("Step recording is off on this Janus.")
        self.body = {"enabled": True, "traces": []}
        self.page.get_by_role("button", name="Refresh runs", exact=True).click()
        expect(panel).to_contain_text("No runs recorded yet.")
        self.runs_status = 503
        self.page.get_by_role("button", name="Refresh runs", exact=True).click()
        expect(self.page.get_by_role("alert")).to_contain_text("could not be read")
        expect(self.page.locator(".run-node")).to_have_count(0)

    def test_without_the_graphs_shape_the_run_still_shows_the_way_it_took(self):
        self.graph_status = 503
        self.open()
        expect(self.page.locator(".run-edge.taken")).to_have_count(12)
        expect(self.page.locator(".run-edge")).to_have_count(12)
        expect(self.page.get_by_role("alert")).to_have_count(0)

    def test_it_fits_a_phone_and_reads_in_both_themes(self):
        # The theme fades in; its end state is what is measured.
        self.page.emulate_media(reduced_motion="reduce")
        self.body["traces"][0] = proposed_change()
        self.open()
        for width in (1440, 1024, 390):
            self.page.set_viewport_size({"width": width, "height": 900})
            for theme in ("dark", "light"):
                with self.subTest(width=width, theme=theme):
                    self.page.evaluate("t => document.documentElement.dataset.theme = t", theme)
                    # Nothing leaves the page; on a phone the graph is wider than the page and moves inside its column.
                    outside, page_overflow, graph_moves = self.page.evaluate("""() => {
                      const panel = document.querySelector('.run-graph-panel').getBoundingClientRect();
                      const column = document.querySelector('.run-graph-column');
                      return [[...document.querySelectorAll('.run-graph-panel *')]
                        .filter(n => !n.closest('.run-canvas') && n.getBoundingClientRect().right > panel.right + 1)
                        .map(n => n.className).slice(0, 5),
                        document.documentElement.scrollWidth > innerWidth, column.scrollWidth > column.clientWidth]; }""")
                    self.assertEqual((outside, page_overflow, graph_moves), ([], False, width == 390))
                    clipped = self.page.evaluate("""() => [...document.querySelectorAll('.run-node, .run-node span')]
                        .filter(n => n.scrollWidth > n.clientWidth + 1 && n.clientWidth > 0).map(n => n.innerText)""")
                    self.assertEqual(clipped, [])
                    for selector in ('.run-node[data-state="idle"] .run-node-text', '.run-node[data-state="waiting"] .run-node-text',
                                     ".run-line-why", ".run-line-time", ".run-row-meta"):
                        self.assertGreaterEqual(self.page.evaluate(CONTRAST, selector), 4.5, selector)

    def test_it_follows_the_design_system_in_words_a_user_knows(self):
        self.open()
        self.page.locator(".run-line").nth(3).get_by_role("button").click()
        for theme in ("dark", "light"):
            self.page.evaluate("t => document.documentElement.dataset.theme = t", theme)
            measured = self.page.evaluate(design.MEASURE, [design.BUTTONS, design.FIELDS, design.GLYPHS])
            self.assertEqual({float(size) for size in measured["sizes"]} - design.TYPE_SCALE, set())
            self.assertEqual(set(measured["weights"]) - design.WEIGHTS, set())
            self.assertEqual({control["h"] for control in measured["controls"]} - set(design.CONTROL_HEIGHTS), set())
            self.assertEqual((measured["targets"], measured["glyphButtons"]), ([], []))
        self.assertIsNone(plain.INTERNAL.search(self.page.locator(".workspace").inner_text()))

    def test_a_late_answer_never_reaches_the_next_account(self):
        self.hold = True
        self.open()
        expect(self.page.get_by_text("Reading the recorded runs…", exact=True)).to_be_visible()
        self.page.keyboard.press("Control+k")
        self.page.locator("#commandSearch").fill("Settings")
        self.page.locator("#commandSearch").press("Enter")
        self.page.get_by_role("region", name="Profile").get_by_role("button", name="Sign out", exact=True).click()
        self.page.get_by_placeholder("you@example.com").fill("second@example.test")
        self.page.get_by_placeholder("Password", exact=True).fill("fixture-password")
        self.page.get_by_role("button", name="Sign in", exact=True).click()
        expect(self.page.locator(".sidebar-footer")).to_contain_text("Second Owner")
        self.open_from_dashboards()
        expect(self.page.get_by_text("Reading the recorded runs…", exact=True)).to_be_visible()
        navigation.wait_for_count(self.page, self.held, 2)
        self.held.pop(0).fulfill(json=self.body)
        self.page.wait_for_timeout(200)
        expect(self.page.locator(".run-row")).to_have_count(0)
        self.held.pop(0).fulfill(json={"enabled": True, "traces": []})
        expect(self.page.locator(".run-graph-panel")).to_contain_text("No runs recorded yet.")

    def test_the_command_palette_and_the_view_menu_open_it(self):
        self.page.goto(self.base + "/")
        expect(self.page.get_by_text("First chat history", exact=True)).to_be_visible()
        self.page.keyboard.press("Control+k")
        self.page.locator("#commandSearch").fill("Run graph")
        self.page.locator("#commandSearch").press("Enter")
        expect(self.page.locator(".workspace-title h1")).to_have_text("Run graph")
        expect(self.page.locator(".run-row")).to_have_count(2)
        self.page.locator(".sidebar").get_by_role("button", name="Knowledge", exact=True).click()
        self.page.get_by_role("menubar", name="Application menu").get_by_role("menuitem", name="View", exact=True).click()
        self.page.get_by_role("menu", name="View", exact=True).get_by_role(
            "menuitem", name="Run graph", exact=True).click()
        expect(self.page.locator(".workspace-title h1")).to_have_text("Run graph")


if __name__ == "__main__":
    unittest.main()
