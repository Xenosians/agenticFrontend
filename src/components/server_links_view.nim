## Model Store > IT assets (owner decision 4 Dec 2026: "Rename it 'IT assets': the asset inventory (search, owner,
## status) on top, your Proxmox/Tailscale connections below as 'Server connections'").
##
## The inventory is read-only here; changing an owner goes through chat and its approval. Below it the signed-in
## account connects its own Proxmox and Tailscale (owner decision, 17 November). Saved links are listed without
## secrets; the AI service stores each secret encrypted for this account and uses the link for the account's chat,
## tools and dashboards. An account without a link uses the machine's default, when the machine has one.

include karax/prelude
import karax/kdom
import ../app/[types, extension_bridge, server_links, work_bridge]
import ../api/work_overview

proc linkStatus(link: ServerLink, connected: string): VNode =
  buildHtml(p(class = "server-link-status")):
    if link.kind.len == 0:
      text "Not connected. Janus uses this computer's default link, if it has one."
    else:
      text connected

proc renderProxmoxLink(state: AppState, link: ServerLink): VNode =
  let existing = link.kind.len > 0
  result = buildHtml(section(class = "server-link", `data-kind` = "proxmox")):
    h4: text "Proxmox VE"
    linkStatus(link, "Connected: " & link.host & " as " & link.identity &
      (if link.verifyTls: "" else: " (certificate not verified)"))
    tdiv(class = "plugin-field"):
      label(`for` = "proxmoxLinkUrl"): text "Address"
      input(id = "proxmoxLinkUrl", `type` = "url", placeholder = "https://pve.example.org:8006",
            value = cstring(state.proxmoxLinkUrl), spellcheck = "false", autocomplete = "off"):
        proc oninput(event: Event, node: VNode) = state.proxmoxLinkUrl = $node.value
    tdiv(class = "plugin-field"):
      label(`for` = "proxmoxLinkTokenId"): text "API token"
      input(id = "proxmoxLinkTokenId", `type` = "text", placeholder = "user@realm!token-name",
            value = cstring(state.proxmoxLinkTokenId), spellcheck = "false", autocomplete = "off"):
        proc oninput(event: Event, node: VNode) = state.proxmoxLinkTokenId = $node.value
    tdiv(class = "plugin-field"):
      label(`for` = "proxmoxLinkSecret"): text "Token secret"
      input(id = "proxmoxLinkSecret", `type` = "password", autocomplete = "new-password",
            placeholder = (if existing: "Leave empty to keep the stored secret" else: ""),
            value = cstring(state.proxmoxLinkSecret)):
        proc oninput(event: Event, node: VNode) = state.proxmoxLinkSecret = $node.value
    tdiv(class = "plugin-field"):
      label(`for` = "proxmoxLinkServerName"): text "Certificate name (optional)"
      input(id = "proxmoxLinkServerName", `type` = "text", placeholder = "pve.local",
            value = cstring(state.proxmoxLinkServerName), spellcheck = "false", autocomplete = "off"):
        proc oninput(event: Event, node: VNode) = state.proxmoxLinkServerName = $node.value
    label(class = "server-link-check"):
      input(`type` = "checkbox", checked = state.proxmoxLinkVerifyTls):
        proc onchange(event: Event, node: VNode) = state.proxmoxLinkVerifyTls = not state.proxmoxLinkVerifyTls
      text "Verify the server's certificate"
    tdiv(class = "server-link-actions"):
      button(class = "plugin-primary", disabled = state.extensionBusy or not proxmoxLinkReady(
             state.proxmoxLinkUrl, state.proxmoxLinkTokenId, state.proxmoxLinkSecret, existing)):
        text "Save Proxmox link"
        proc onclick(event: Event, node: VNode) = discard saveProxmoxLink(state)
      if existing:
        button(class = "plugin-secondary", disabled = state.extensionBusy):
          text "Remove Proxmox link"
          proc onclick(event: Event, node: VNode) = discard removeServerLink(state, "proxmox")

proc renderTailscaleLink(state: AppState, link: ServerLink): VNode =
  let existing = link.kind.len > 0
  result = buildHtml(section(class = "server-link", `data-kind` = "tailscale")):
    h4: text "Tailscale"
    linkStatus(link, "Connected as " & link.identity)
    tdiv(class = "plugin-field"):
      label(`for` = "tailscaleLinkClientId"): text "OAuth client ID"
      input(id = "tailscaleLinkClientId", `type` = "text", value = cstring(state.tailscaleLinkClientId),
            spellcheck = "false", autocomplete = "off"):
        proc oninput(event: Event, node: VNode) = state.tailscaleLinkClientId = $node.value
    tdiv(class = "plugin-field"):
      label(`for` = "tailscaleLinkSecret"): text "Client secret"
      input(id = "tailscaleLinkSecret", `type` = "password", autocomplete = "new-password",
            placeholder = (if existing: "Leave empty to keep the stored secret" else: ""),
            value = cstring(state.tailscaleLinkSecret)):
        proc oninput(event: Event, node: VNode) = state.tailscaleLinkSecret = $node.value
    tdiv(class = "server-link-actions"):
      button(class = "plugin-primary", disabled = state.extensionBusy or not tailscaleLinkReady(
             state.tailscaleLinkClientId, state.tailscaleLinkSecret, existing)):
        text "Save Tailscale link"
        proc onclick(event: Event, node: VNode) = discard saveTailscaleLink(state)
      if existing:
        button(class = "plugin-secondary", disabled = state.extensionBusy):
          text "Remove Tailscale link"
          proc onclick(event: Event, node: VNode) = discard removeServerLink(state, "tailscale")

proc renderAssetRow(row: AssetRow): VNode =
  buildHtml(tr):
    td(class = "asset-id"): text row.id
    td: text row.name
    td: text assetStatusLabel(row.kind)
    td: text assetStatusLabel(row.status)
    td: text (if row.owner.len > 0: row.owner else: "Unassigned")
    td: text shownOrDash(row.location)

proc renderAssetInventory(state: AppState): VNode =
  result = buildHtml(section(class = "asset-inventory", `aria-labelledby` = "assetInventoryTitle")):
    tdiv(class = "plugin-section-heading"):
      tdiv:
        h3(id = "assetInventoryTitle"): text "Asset inventory"
        p: text "Devices and equipment Janus knows about, with owner and status. Ask in chat to assign or " &
          "unassign one; the change needs your approval."
    form(class = "asset-filters", role = "search", `aria-label` = "Search assets"):
      tdiv(class = "plugin-field"):
        label(`for` = "assetTextFilter"): text "Find an asset"
        input(id = "assetTextFilter", `type` = "search", placeholder = "Name, ID or serial",
              value = cstring(state.assetTextFilter), maxlength = "200"):
          proc oninput(event: Event, node: VNode) = state.assetTextFilter = $node.value
      tdiv(class = "plugin-field"):
        label(`for` = "assetStatusFilter"): text "Status"
        select(id = "assetStatusFilter", class = "plugin-select", value = cstring(state.assetStatusFilter)):
          for (value, label) in [("", "Any status"), ("in_use", "In use"), ("available", "Available"),
                                 ("repair", "In repair"), ("retired", "Retired")]:
            option(value = cstring(value), selected = (state.assetStatusFilter == value)): text label
          proc onchange(event: Event, node: VNode) = state.assetStatusFilter = $node.value
      button(class = "secondary-action", `type` = "submit", disabled = state.assetInventoryBusy):
        text (if state.assetInventoryBusy: "Searching…" else: "Search")
      proc onsubmit(event: Event, node: VNode) =
        event.preventDefault()
        discard refreshAssetInventory(state)
    if state.assetInventoryError.len > 0:
      p(class = "operation-error", role = "alert"): text state.assetInventoryError
    elif state.assetInventoryLoaded and state.assetInventory.assets.len == 0:
      p(class = "skills-empty"): text "No assets match."
    if state.assetInventory.assets.len > 0:
      table(class = "asset-table"):
        thead:
          tr:
            for heading in ["ID", "Name", "Type", "Status", "Owner", "Location"]:
              th(scope = "col"): text heading
        tbody:
          for row in state.assetInventory.assets:
            renderAssetRow(row)
      if state.assetInventory.truncated:
        p(class = "skills-note"): text "Showing the first 25. Search to narrow the list."

proc renderServerLinks*(state: AppState): VNode =
  let links = serverLinks(state.extensionCatalog)
  if not state.assetInventoryLoaded and not state.assetInventoryBusy and state.assetInventoryError.len == 0:
    discard refreshAssetInventory(state)
  result = buildHtml(tdiv(class = "plugin-content-section server-links")):
    renderAssetInventory(state)
    section(class = "server-connections", `aria-labelledby` = "serverConnectionsTitle"):
      tdiv(class = "plugin-section-heading"):
        tdiv:
          h3(id = "serverConnectionsTitle"): text "Server connections"
          p: text "Your own Proxmox and Tailscale. Janus stores each secret encrypted for your account " &
            "and uses these links for your chats, tools and dashboards."
      renderProxmoxLink(state, linkOf(links, "proxmox"))
      renderTailscaleLink(state, linkOf(links, "tailscale"))
