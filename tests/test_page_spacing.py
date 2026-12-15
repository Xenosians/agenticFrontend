"""Page spacing (owner report 6 Dec 2026: "fix the spacing on a couple of the pages, dashboards etc; the UI and chat
interface is good but a couple of things is off with the spacings only").

Each check measures what the built page renders (the 4px spacing grid of test_design_system), on the pages and
dashboards the owner meant; the chat interface is left as it is:
- a stacked block never touches the bordered box above or below it (a search field and its results, a list and the
  note under it, a table header and its first row);
- a bordered panel heading lines up with the page column it belongs to (Automation, Topology & PCB);
- a note inside a centred row or a stacked form carries no stray bottom margin that pushes it off its row;
- a panel's inner space is even: the last note does not add its own margin to the panel's padding;
- the Tasks list keeps every ticket visible and its header on its own line;
- the IT assets checkbox keeps the field grid's gap above and below it.

Isolated HTTP fixtures only. Run after rebuilding: python tests/test_page_spacing.py
"""
import unittest

from playwright.sync_api import expect

import test_engineering as engineering
import test_extension_stores as stores
import test_learning as learning
import test_operations as operations
import test_server_links as server_links
import test_tasks as tasks
import test_workflows as workflows

# The design system's grid (test_design_system: "a 4px spacing grid"); 8px is the smallest gap between blocks.
MIN_GAP = 8

GAP = """([upper, lower]) => {
  const a = document.querySelector(upper), b = document.querySelector(lower);
  if (!a || !b) return null;
  return Math.round(b.getBoundingClientRect().top - a.getBoundingClientRect().bottom);
}"""

EDGES = """([outer, inner]) => {
  const a = document.querySelector(outer).getBoundingClientRect();
  const b = document.querySelector(inner).getBoundingClientRect();
  return {left: Math.round(b.left - a.left), right: Math.round(a.right - b.right)};
}"""

MARGIN = """(selector) => [...document.querySelectorAll(selector)]
  .filter((n) => n.getBoundingClientRect().width > 0)
  .map((n) => { const s = getComputedStyle(n); return [parseFloat(s.marginTop), parseFloat(s.marginBottom)]; })"""

INSET = """(selector) => {
  const box = document.querySelector(selector);
  const s = getComputedStyle(box);
  const kids = [...box.children].filter((n) => n.getBoundingClientRect().height > 0);
  const r = box.getBoundingClientRect();
  const top = Math.min(...kids.map((n) => n.getBoundingClientRect().top)) - r.top - parseFloat(s.borderTopWidth);
  const bottom = r.bottom - parseFloat(s.borderBottomWidth) - Math.max(...kids.map((n) => n.getBoundingClientRect().bottom));
  return {top: Math.round(top), bottom: Math.round(bottom)};
}"""


class TaskSpacingTests(tasks.TaskTests):
    def test_page_gutters_step_down_on_the_spacing_grid_and_stay_symmetric(self):
        for width, expected in ((360, 16), (768, 20), (1440, 24)):
            with self.subTest(width=width):
                self.page.set_viewport_size({"width": width, "height": 900})
                self.open_tasks()
                inset = self.page.evaluate("""() => {
                  const page = document.querySelector('.tasks-page');
                  const style = getComputedStyle(page);
                  return {left: parseFloat(style.paddingLeft), right: parseFloat(style.paddingRight),
                          overflow: page.scrollWidth - page.clientWidth}; }""")
                self.assertEqual(inset["left"], expected, inset)
                self.assertEqual(inset["right"], expected, inset)
                self.assertLessEqual(inset["overflow"], 1, inset)
        self.assertEqual(self.errors, [])

    def test_the_ticket_list_shows_every_ticket_and_its_header_on_its_own_line(self):
        self.page.set_viewport_size({"width": 1440, "height": 520})
        tickets = [dict(tasks.TICKETS[index % 2], key=f"SUP-{40 - index}") for index in range(12)]
        self.ticket_reply = (200, {"ok": True, "schema": "tickets-overview.v1", "count": len(tickets),
                                   "truncated": False, "tickets": tickets})
        self.open_tasks()
        expect(self.page.locator(".ticket-row")).to_have_count(12)
        found = self.page.evaluate("""() => {
          const list = document.querySelector('.ticket-list').getBoundingClientRect();
          const head = document.querySelector('.ticket-list-head');
          const text = head.querySelector('span').getBoundingClientRect();
          const rows = [...document.querySelectorAll('.ticket-row')].map((n) => n.getBoundingClientRect());
          return {headBottom: Math.round(head.getBoundingClientRect().bottom), headTextBottom: Math.round(text.bottom),
                  firstRowTop: Math.round(rows[0].top), lastRowBottom: Math.round(rows[rows.length - 1].bottom),
                  listBottom: Math.round(list.bottom), rowHeights: rows.map((r) => Math.round(r.height))};
        }""")
        # The header's text sits inside the header, above the first ticket (it overlapped it).
        self.assertLessEqual(found["headTextBottom"], found["headBottom"], found)
        self.assertGreaterEqual(found["firstRowTop"], found["headBottom"], found)
        # A short window scrolls the page; the bordered list never clips its last tickets.
        self.assertLessEqual(found["lastRowBottom"], found["listBottom"], found)
        self.assertTrue(all(height >= 32 for height in found["rowHeights"]), found)
        self.assertEqual(self.errors, [])

    def test_tasks_shares_the_page_column_of_the_other_pages(self):
        self.page.set_viewport_size({"width": 1440, "height": 900})
        self.open_tasks()
        tasks_title = self.page.locator(".tasks-view .page-title").bounding_box()
        tasks_header = self.page.locator(".tasks-view .page-header").bounding_box()
        self.page.locator(".sidebar-nav").get_by_role("button", name="Search", exact=True).click()
        expect(self.page.locator(".workspace-title h1")).to_have_text("Search")
        search_title = self.page.locator(".developer-view .page-title").bounding_box()
        search_header = self.page.locator(".developer-view .page-header").bounding_box()
        # The same left edge, top and width as every other page (it sat 24px left of and 32px above them).
        self.assertEqual((round(tasks_title["x"]), round(tasks_title["y"]), round(tasks_header["width"])),
                         (round(search_title["x"]), round(search_title["y"]), round(search_header["width"])))
        self.assertEqual(self.errors, [])


class StoreSpacingTests(stores.ExtensionStoreViewTests):
    def test_the_search_field_never_touches_the_list_it_filters(self):
        for section, results in (("Tools", ".tool-packages"), ("Plugin Store", ".store-grid")):
            with self.subTest(section=section):
                self.open_store(section)
                gap = self.page.evaluate(GAP, [".store-search", results])
                self.assertIsNotNone(gap, section)
                self.assertGreaterEqual(gap, MIN_GAP, f"{section}: search field touches its results")
        self.assertEqual(self.errors, [])


class OperationsSpacingTests(operations.OperationsTests):
    def test_a_note_under_a_card_list_keeps_the_grid_gap(self):
        self.open_operations()
        expect(self.page.locator(".tailnet-device").first).to_be_visible()
        expect(self.page.locator(".backup-guest").first).to_be_visible()
        for upper, lower in ((".tailnet-device-list", ".tailnet-dns"),
                             (".backup-guest-list", ".backup-storages"),
                             (".physical-disk-list", ".physical-disk-list + .operation-note")):
            with self.subTest(note=lower):
                gap = self.page.evaluate(GAP, [upper, lower])
                self.assertIsNotNone(gap, lower)
                self.assertGreaterEqual(gap, MIN_GAP, f"{lower} touches the cards above it")
        self.assert_safe()

    def test_a_dashboard_panel_has_even_inner_space(self):
        self.open_operations()
        expect(self.page.locator(".tailnet-dns")).to_be_visible()
        inset = self.page.evaluate(INSET, ".tailnet-dashboard")
        # The panel's padding alone frames its content: the closing note adds no margin of its own.
        self.assertLessEqual(abs(inset["top"] - inset["bottom"]), 2, inset)
        self.assert_safe()


class WorkflowSpacingTests(workflows.WorkflowTests):
    def test_the_panel_heading_lines_up_with_the_page_column(self):
        self.page.set_viewport_size({"width": 1440, "height": 900})
        self.open_first_chat()
        self.open_automation_page()
        edges = self.page.evaluate(EDGES, [".automation-panel .workspace-panel-heading", ".workflow-panel > .page-header"])
        self.assertEqual(edges, {"left": 0, "right": 0})
        # Notes inside the editor's stacked forms sit on the form's own gap, with no stray bottom margin.
        self.assertTrue(all(bottom == 0 for _top, bottom in self.page.evaluate(
            MARGIN, ".workflow-run-form .operation-note, .workflow-inspector .operation-note")))
        self.assert_clean()


class EngineeringSpacingTests(engineering.EngineeringTests):
    def test_the_panel_heading_lines_up_and_the_netlist_row_is_centred(self):
        self.page.set_viewport_size({"width": 1440, "height": 900})
        self.open_first_chat()
        self.open_engineering()
        edges = self.page.evaluate(EDGES, [".topology-panel .workspace-panel-heading", ".workflow-panel > .page-header"])
        self.assertEqual(edges, {"left": 0, "right": 0})
        self.assertTrue(all(bottom == 0 for _top, bottom in self.page.evaluate(
            MARGIN, ".topology-add .operation-note, .topology-inspector .operation-note")))
        self.page.locator(".simulation-tab", has_text="PCB").click()
        expect(self.page.locator(".netlist-picker")).to_be_visible()
        # The file name sits on the row's centre line with its button, not lifted by a bottom margin.
        self.assertEqual(self.page.evaluate(MARGIN, ".netlist-selected"), [[0, 0]])
        offsets = self.page.evaluate("""() => {
          const row = document.querySelector('.netlist-picker').getBoundingClientRect();
          const middle = (n) => { const r = n.getBoundingClientRect(); return r.top + r.height / 2; };
          return [...document.querySelectorAll('.netlist-picker > :not(input)')]
            .map((n) => Math.round(Math.abs(middle(n) - (row.top + row.height / 2)))); }""")
        self.assertTrue(all(offset <= 1 for offset in offsets), offsets)
        self.assert_clean()


class ServerLinkSpacingTests(server_links.ServerLinkTests):
    def test_the_connection_form_keeps_the_field_gap(self):
        self.open_servers()
        card = self.card("proxmox")
        expect(card).to_be_visible()
        gaps = self.page.evaluate("""() => {
          const card = document.querySelector(".server-link[data-kind='proxmox']");
          const box = (n) => n.getBoundingClientRect();
          const rows = [...card.querySelectorAll(':scope > .plugin-field, :scope > .server-link-check, '
                                                + ':scope > .server-link-actions')].map(box);
          return rows.slice(1).map((row, index) => Math.round(row.top - rows[index].bottom)); }""")
        # Address, API token, Token secret, Certificate name, the certificate check, then the actions.
        self.assertEqual(len(gaps), 5, gaps)
        self.assertTrue(all(gap >= MIN_GAP for gap in gaps), gaps)
        self.assertEqual(self.errors, [])


class LearningSpacingTests(learning.LearningTests):
    def test_the_empty_state_does_not_sit_on_the_next_section(self):
        self.catalog["datasets"] = []
        self.open_learning_page()
        expect(self.page.locator(".learning-panel .empty-card")).to_contain_text("No training datasets yet")
        expect(self.page.locator(".learning-corrections")).to_be_visible()
        gap = self.page.evaluate(GAP, [".learning-panel .empty-card", ".learning-corrections"])
        self.assertGreaterEqual(gap, MIN_GAP, "the empty card touches the corrections section's rule")
        self.assertEqual(self.errors, [])


SUITES = (TaskSpacingTests, StoreSpacingTests, OperationsSpacingTests, WorkflowSpacingTests, EngineeringSpacingTests,
          ServerLinkSpacingTests, LearningSpacingTests)


def load_tests(loader, _tests, _pattern):
    return unittest.TestSuite(suite(name) for suite in SUITES for name in loader.getTestCaseNames(suite)
                              if name in suite.__dict__)


if __name__ == "__main__":
    unittest.main(verbosity=2)
