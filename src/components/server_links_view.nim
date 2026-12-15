## Model Store > IT assets (owner decision 4 Dec 2026: "Rename it 'IT assets': the asset inventory (search, owner,
## status) on top, your Proxmox/Tailscale connections below as 'Server connections'").
##
## The inventory is read-only here; changing an owner goes through chat and its approval. Below it the signed-in
## account connects its own Proxmox and Tailscale (owner decision, 17 November). Saved links are listed without
## secrets; the AI service stores each secret encrypted for this account and uses the link for the account's chat,
## tools and dashboards. An account without a link uses the machine's default, when the machine has one.

include karax/prelude
import karax/kdom
import ../app/[types, extension_bridge, server_links, work_bridge, backend_bridge]
import ../api/work_overview

proc linkStatus(link: ServerLink, connected: string): VNode =
  buildHtml(p(class = "server-link-status")):
    if link.kind.len == 0:
      text "Not connected. Janus uses this computer's default link, if it has one."
    else:
      text connected

proc renderJiraLink(state: AppState, link: ServerLink, idPrefix = "", allowRemove = true): VNode =
  let existing = link.kind.len > 0
  let urlId = idPrefix & "jiraLinkUrl"
  let emailId = idPrefix & "jiraLinkEmail"
  let tokenId = idPrefix & "jiraLinkToken"
  result = buildHtml(section(class = "server-link", `data-kind` = "jira")):
    h4: text "Jira"
    linkStatus(link, "Configured: " & link.host & " as " & link.identity)
    tdiv(class = "plugin-field"):
      label(`for` = cstring(urlId)): text "Jira HTTPS address"
      input(id = cstring(urlId), `type` = "url", placeholder = "https://example.atlassian.net",
            value = cstring(state.jiraLinkBaseUrl), spellcheck = "false", autocomplete = "url"):
        proc oninput(event: Event, node: VNode) = state.jiraLinkBaseUrl = $node.value
    tdiv(class = "plugin-field"):
      label(`for` = cstring(emailId)): text "Jira account email"
      input(id = cstring(emailId), `type` = "email", placeholder = "you@example.com",
            value = cstring(state.jiraLinkEmail), spellcheck = "false", autocomplete = "username"):
        proc oninput(event: Event, node: VNode) = state.jiraLinkEmail = $node.value
    tdiv(class = "plugin-field"):
      label(`for` = cstring(tokenId)): text "Jira API token"
      input(id = cstring(tokenId), `type` = "password", autocomplete = "new-password",
            placeholder = (if existing: "Leave empty to keep the stored token" else: ""),
            value = cstring(state.jiraLinkApiToken)):
        proc oninput(event: Event, node: VNode) = state.jiraLinkApiToken = $node.value
    tdiv(class = "server-link-actions"):
      button(class = "plugin-primary", disabled = state.extensionBusy or not jiraLinkReady(
             state.jiraLinkBaseUrl, state.jiraLinkEmail, state.jiraLinkApiToken, existing)):
        text "Save Jira link"
        proc onclick(event: Event, node: VNode) = discard saveJiraLink(state)
      if existing and allowRemove:
        button(class = "plugin-secondary", disabled = state.extensionBusy):
          text "Remove Jira link"
          proc onclick(event: Event, node: VNode) = discard removeServerLink(state, "jira")

proc renderProxmoxLink(state: AppState, link: ServerLink, idPrefix = "", allowRemove = true): VNode =
  let existing = link.kind.len > 0
  let urlId = idPrefix & "proxmoxLinkUrl"
  let tokenId = idPrefix & "proxmoxLinkTokenId"
  let secretId = idPrefix & "proxmoxLinkSecret"
  let serverNameId = idPrefix & "proxmoxLinkServerName"
  let caId = idPrefix & "proxmoxLinkCa"
  result = buildHtml(section(class = "server-link", `data-kind` = "proxmox")):
    h4: text "Proxmox VE"
    linkStatus(link, "Configured: " & link.host & " as " & link.identity &
      (if link.caConfigured: " (private CA pinned)" else: "") &
      (if link.verifyTls: "" else: " (certificate not verified)"))
    tdiv(class = "plugin-field"):
      label(`for` = cstring(urlId)): text "Address"
      input(id = cstring(urlId), `type` = "url", placeholder = "https://pve.example.org:8006",
            value = cstring(state.proxmoxLinkUrl), spellcheck = "false", autocomplete = "off"):
        proc oninput(event: Event, node: VNode) = state.proxmoxLinkUrl = $node.value
    tdiv(class = "plugin-field"):
      label(`for` = cstring(tokenId)): text "API token"
      input(id = cstring(tokenId), `type` = "text", placeholder = "user@realm!token-name",
            value = cstring(state.proxmoxLinkTokenId), spellcheck = "false", autocomplete = "off"):
        proc oninput(event: Event, node: VNode) = state.proxmoxLinkTokenId = $node.value
    tdiv(class = "plugin-field"):
      label(`for` = cstring(secretId)): text "Token secret"
      input(id = cstring(secretId), `type` = "password", autocomplete = "new-password",
            placeholder = (if existing: "Leave empty to keep the stored secret" else: ""),
            value = cstring(state.proxmoxLinkSecret)):
        proc oninput(event: Event, node: VNode) = state.proxmoxLinkSecret = $node.value
    tdiv(class = "plugin-field"):
      label(`for` = cstring(serverNameId)): text "Certificate name (optional)"
      input(id = cstring(serverNameId), `type` = "text", placeholder = "pve.local",
            value = cstring(state.proxmoxLinkServerName), spellcheck = "false", autocomplete = "off"):
        proc oninput(event: Event, node: VNode) = state.proxmoxLinkServerName = $node.value
    tdiv(class = "plugin-field"):
      label(`for` = cstring(caId)): text "CA certificate (optional)"
      textarea(id = cstring(caId), rows = "3", spellcheck = "false",
               placeholder = (if link.caConfigured: "Leave empty to keep the stored CA certificate"
                              else: "Paste the PEM CA certificate when the server uses a private CA"),
               value = cstring(state.proxmoxLinkCa)):
        proc oninput(event: Event, node: VNode) = state.proxmoxLinkCa = $node.value
    tdiv(class = "server-link-actions"):
      button(class = "plugin-primary", disabled = state.extensionBusy or not proxmoxLinkReady(
             state.proxmoxLinkUrl, state.proxmoxLinkTokenId, state.proxmoxLinkSecret, existing)):
        text "Save Proxmox link"
        proc onclick(event: Event, node: VNode) = discard saveProxmoxLink(state)
      if existing and allowRemove:
        button(class = "plugin-secondary", disabled = state.extensionBusy):
          text "Remove Proxmox link"
          proc onclick(event: Event, node: VNode) = discard removeServerLink(state, "proxmox")

proc renderTailscaleLink(state: AppState, link: ServerLink, idPrefix = "", allowRemove = true): VNode =
  let existing = link.kind.len > 0
  let clientId = idPrefix & "tailscaleLinkClientId"
  let secretId = idPrefix & "tailscaleLinkSecret"
  result = buildHtml(section(class = "server-link", `data-kind` = "tailscale")):
    h4: text "Tailscale"
    linkStatus(link, "Configured as " & link.identity)
    tdiv(class = "plugin-field"):
      label(`for` = cstring(clientId)): text "OAuth client ID"
      input(id = cstring(clientId), `type` = "text", value = cstring(state.tailscaleLinkClientId),
            spellcheck = "false", autocomplete = "off"):
        proc oninput(event: Event, node: VNode) = state.tailscaleLinkClientId = $node.value
    tdiv(class = "plugin-field"):
      label(`for` = cstring(secretId)): text "Client secret"
      input(id = cstring(secretId), `type` = "password", autocomplete = "new-password",
            placeholder = (if existing: "Leave empty to keep the stored secret" else: ""),
            value = cstring(state.tailscaleLinkSecret)):
        proc oninput(event: Event, node: VNode) = state.tailscaleLinkSecret = $node.value
    tdiv(class = "server-link-actions"):
      button(class = "plugin-primary", disabled = state.extensionBusy or not tailscaleLinkReady(
             state.tailscaleLinkClientId, state.tailscaleLinkSecret, existing)):
        text "Save Tailscale link"
        proc onclick(event: Event, node: VNode) = discard saveTailscaleLink(state)
      if existing and allowRemove:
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
          p: text "Your own Jira, Proxmox and Tailscale. Janus stores each secret encrypted for your account " &
            "and uses these links for your chats, tools and dashboards."
      renderJiraLink(state, linkOf(links, "jira"))
      renderProxmoxLink(state, linkOf(links, "proxmox"))
      renderTailscaleLink(state, linkOf(links, "tailscale"))

proc renderProviderAuthPrompt*(state: AppState): VNode =
  let provider = state.providerAuthPrompt
  if provider notin ["jira", "proxmox", "tailscale"]:
    return buildHtml(tdiv())
  let title = case provider
    of "jira": "Connect Jira"
    of "proxmox": "Connect Proxmox VE"
    else: "Connect Tailscale"
  let help = case provider
    of "jira": "Use a Jira API token for this account. The token is never sent to the model."
    of "proxmox": "Use a least-privilege Proxmox API token. The token is never sent to the model."
    else: "Use a Tailscale OAuth client with the smallest required scope. The secret is never sent to the model."
  let links = serverLinks(state.extensionCatalog)
  result = buildHtml(tdiv(class = "proxmox-confirm-backdrop server-credential-backdrop")):
    section(class = "proxmox-confirm server-credential-dialog", role = "dialog", `aria-modal` = "true",
            `aria-labelledby` = "providerCredentialTitle"):
      h3(id = "providerCredentialTitle"): text title
      p(class = "proxmox-confirm-text"): text help
      p(class = "proxmox-confirm-warning"):
        strong: text "Janus could not connect because credentials are missing."
        text " Save the link to your account, or use it for the original request only. Janus resends that request only when you press the matching button."
      p(class = "skills-note"):
        text "Use once keeps the credential encrypted for this request for up to one hour. Save stores it in your account's encrypted connections."
      if provider == "jira":
        renderJiraLink(state, linkOf(links, "jira"), "prompt-", allowRemove = false)
      elif provider == "proxmox":
        renderProxmoxLink(state, linkOf(links, "proxmox"), "prompt-", allowRemove = false)
      else:
        renderTailscaleLink(state, linkOf(links, "tailscale"), "prompt-", allowRemove = false)
      if state.extensionError.len > 0:
        p(class = "operation-error", role = "alert"): text state.extensionError
      tdiv(class = "proxmox-confirm-actions"):
        button(class = "plugin-primary", disabled = state.extensionBusy):
          text "Use for this request only"
          proc onclick(event: Event, node: VNode) = discard submitProviderCredentialOnce(state)
        button(class = "secondary-action", disabled = state.extensionBusy):
          text "Not now"
          proc onclick(event: Event, node: VNode) =
            closeProviderAuthPrompt(state)
            redraw(kxi)
