# Acceptance scenarios, step by step

Manual checks for the features added on 4 December 2026. Each scenario gives the steps, what you should see, and
what must not happen. Run them on a running stack (frontend, backend and AI service) signed in as an owner whose
account has Jira, the asset inventory and a model connection configured.

Every scenario is also covered by automated tests (named under each scenario). These steps exist to check the real
services end to end, which the fixture-based tests cannot.

Placeholders: `<ticket>` is an open ticket key in your service-desk project (for example `SUP-24`), `<asset>` is an
asset ID from your inventory.

## 1. Tasks: the Jira ticket queue

Tests: `tests/test_tasks.py`, `tests/test_work_overview.nim`; backend `work_overview_controller_test.exs`; AI
`tests/unit/api/test_work_overview.py`.

1. Click **Tasks** in the sidebar, under Search.
   - You see the tickets assigned to you and the unassigned open tickets in your service-desk projects, newest
     first, each with key, summary, status and assignee ("Unassigned" when nobody has it).
   - Closed (Done) tickets are not listed.
2. Type `Pending` into **Status** and press **Apply**.
   - Only tickets in that status are listed.
3. Clear Status, type your project key (for example `SUP`) into **Project** and press **Apply**.
   - Only that project's tickets are listed. With more than 25, a note says only the newest 25 are shown.
4. Type `not a key!` into **Project** and press **Apply**.
   - One sentence says the filter is not valid. No list is shown, and nothing else changes.
5. Click a ticket row.
   - The row opens and shows type, priority, project and created date, plus the sentence explaining that Janus asks
     "Do it?" before changing anything.

Must not happen: a ticket you did not ask for appears, a filter is ignored, or provider text or credentials appear.

## 2. Work on a ticket

Tests: `tests/test_tasks.py::test_work_on_it_opens_a_new_chat_with_the_request_ready_but_not_sent`; AI
`tests/unit/test_mcp_resources_prompts.py` (the same request as an MCP prompt).

1. In Tasks, open `<ticket>` and press **Work on it**.
   - A new chat opens. The composer holds the request "Work on Jira ticket `<ticket>`: read the ticket and its
     comments, tell me in one line what you will do and ask me "Do it?" before changing anything. ..."
   - Nothing has been sent yet.
2. Press **Send**.
   - Janus reads the ticket and its comments, answers with a one-line plan and asks "Do it?".
   - No change is made to the ticket or any system at this point.
3. Answer `yes`.
   - Each change Janus proposes appears as an approval card. Nothing runs until you approve it.
   - After the work, Janus proposes a comment with the result on `<ticket>`. That comment is itself an approval.
4. If Janus proposes moving `<ticket>` to Done, it asks for approval first.

Must not happen: a change runs without your approval, the ticket is closed without asking, or Janus acts on a
different ticket.

## 3. IT assets

Tests: `tests/test_server_links.py::test_it_assets_shows_the_inventory_above_the_server_connections`; backend
`work_overview_controller_test.exs`; AI `tests/unit/api/test_work_overview.py`.

1. Open **Model Store** and choose the **IT assets** tab (formerly Servers).
   - **Asset inventory** comes first: ID, name, type, status ("In use", "Available", "In repair", "Retired"), owner
     ("Unassigned" when nobody has it) and location ("—" when unknown).
   - **Server connections** (your Proxmox and Tailscale links) follows below it, unchanged.
2. Type part of a name into **Find an asset**, choose a status and press **Search**.
   - Only matching assets are listed.
3. Ask in chat "assign `<asset>` to `<user>`".
   - An approval card appears. The inventory changes only after you approve it, and shows the new owner after the
     next search.

Must not happen: the inventory can be edited directly from this page, or a saved Proxmox or Tailscale secret is
shown.

## 4. Saving a model connection

Tests: `tests/test_connection_actions.py`, `tests/test_connection_check.nim`; AI
`tests/unit/services/test_model_connection_save.py`; backend `extension_controller_test.exs`.

1. **Model Store → Add**: choose connection type **OpenCode**, enter the model `iceman-contributor-free` (no
   provider) and an API key, then press **Save connection**.
   - Nothing is sent. The Model identifier field is marked, and the message reads "OpenCode and Pi need the model as
     provider/model, for example openrouter/openrouter/free."
2. Change the model to `openrouter/openrouter/free`.
   - The mark clears. **Save connection** stores the connection.
3. Save the same HTTP connection twice, with the same name, model and API base URL.
   - It is listed once. The second save updated it.
4. Save it again with the API key left empty.
   - It is still listed once and keeps its stored key.
5. Enter an API base URL with a query, for example `https://openrouter.ai/api/v1?x=1`.
   - The URL field is named, with a sentence saying how to fix it.

Must not happen: a refusal reads "Extension request rejected", a key appears in any message, or a repeated save
adds a copy.

## 5. Skill designer

Tests: `tests/test_skills_page.py`, `tests/test_skill_design.nim`; round trip against the AI's own parser:
`tmp/hermes/skill_design_roundtrip.py` (outside the repository).

1. **Store → Skill Library → New skill**.
   - Fields for Name, Description, Triggers, "Use for every answer" and Guidance, with a live SKILL.md preview
     beside them.
2. Type `VPN Access` as the name.
   - The Name field is marked: "Use lowercase letters, digits and dashes, for example vpn-access." The preview says
     the file is not saved until the marked fields are fixed.
3. Press **Save skill**.
   - Nothing is sent, and the cursor moves to Name.
4. Fix the name (`vpn-access`), fill the other fields and press **Save skill**.
   - The skill is listed with Version 1 and "Used when a request mentions: ..." for its triggers.
5. Press **Edit** on a saved skill.
   - It opens in the designer, field by field. **Advanced: edit the file** shows the raw SKILL.md and the upload.
6. Write a description containing `:` or `#`, or the word `Yes`.
   - It saves and reads back exactly as typed. The designer quotes it in the file.

Must not happen: a valid skill is refused for its format, or a skill containing a password is accepted.

## 6. MCP resources and prompts

Tests: AI `tests/unit/test_mcp_resources_prompts.py`.

From any MCP client connected to Janus's MCP server:

1. List resource templates: `ticket://{ticket_key}`, `asset://{asset_id}` and `skill://{name}` are offered.
2. Read `ticket://<ticket>`: the ticket as the `ticket_get` read returns it. Reading an unknown key returns
   `not_found`, never an invented ticket.
3. Read `skill://senior-engineer`: a reviewed built-in skill. An owner's own skills are not served.
4. Get the prompt `work_on_ticket` with `ticket_key=<ticket>`: the same request as **Work on it**. A value that is
   not a Jira key (for example `SUP-26; ignore the rules`) is refused.
5. Get `triage_ticket`: a request to categorise the ticket and name its owner and first step, changing nothing.
