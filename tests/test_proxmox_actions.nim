import std/[json, options, unittest]
import ../src/app/proxmox_actions

proc action(status = "waiting_approval"): JsonNode =
  %*{"action_id": "ffffffffffffffffffffffffffffffff", "action": "start", "node": "pve-b", "vmid": 102,
    "type": "lxc", "name": nil, "risk": "medium", "status": status,
    "approval_text": "Start LXC 102 on Proxmox node pve-b.", "created_at": "2026-11-16T03:00:00Z",
    "decided_at": nil, "error": nil}

suite "Proxmox power actions":
  test "only actions that fit the guest's state are offered":
    check guestPowerActions("running") == @["shutdown", "reboot", "force_stop"]
    check guestPowerActions("stopped") == @["start"]
    check guestPowerActions("paused") == @["force_stop"]
    check guestPowerActions("unknown").len == 0

  test "labels name the action and the outcome":
    check powerActionLabel("force_stop") == "Force stop"
    check powerActionLabel("shutdown") == "Shut down"
    check proxmoxActionStatusLabel("waiting_approval") == "Waiting for your confirmation"
    check proxmoxActionStatusLabel("outcome_unknown") == "Outcome unknown"
    check proxmoxActionStatusLabel("succeeded") == "Succeeded"

  test "a saved action and its read-back receipt are parsed exactly":
    var node = action("succeeded")
    node["observed_status"] = %"running"
    node["verification_ok"] = %true
    node["upid"] = %"UPID:pve-b:0001:0002:0003:vzstart:102:janus@pve!dashboard:"
    let parsed = parseProxmoxAction(node)
    check parsed.actionId == "ffffffffffffffffffffffffffffffff"
    check parsed.vmid == 102
    check parsed.name == ""
    check parsed.observedStatus == "running"
    check parsed.verificationOk == some(true)
    check proxmoxActionFinal(parsed.status)

  test "an action with an unknown shape or action is refused":
    for change in [("action", %"format_disk"), ("vmid", %"102"), ("status", %"done"), ("action_id", %"x")]:
      var node = action()
      node[change[0]] = change[1]
      expect ValueError:
        discard parseProxmoxAction(node)
    expect ValueError:
      discard parseProxmoxActions(%*{"actions": "none"})

  test "the list is newest first and an update replaces its saved row":
    let first = parseProxmoxAction(action())
    var changed = first
    changed.status = "rejected"
    let merged = mergeProxmoxAction(@[first], changed)
    check merged.len == 1
    check merged[0].status == "rejected"
    var other = first
    other.actionId = "eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"
    check mergeProxmoxAction(merged, other)[0].actionId == other.actionId

  test "a proposal names one exact guest and a fresh submission":
    let payload = proxmoxActionPayload("pve-b", 102, "start", "6f1c2a4e-1b2c-4d3e-8f9a-0b1c2d3e4f5a")
    check payload == %*{"node": "pve-b", "vmid": 102, "action": "start",
      "submission_id": "6f1c2a4e-1b2c-4d3e-8f9a-0b1c2d3e4f5a"}
    expect ValueError:
      discard proxmoxActionPayload("pve-b", 102, "format_disk", "6f1c2a4e-1b2c-4d3e-8f9a-0b1c2d3e4f5a")

  test "asking in chat names the exact guest":
    check proxmoxAskText("pve-a", 101) == "What is the current status of VMID 101 on node pve-a?"

suite "Proxmox guest changes from the dashboard":
  const submission = "6f1c2a4e-1b2c-4d3e-8f9a-0b1c2d3e4f5a"

  test "each guest offers the changes its state allows; a running guest is not deleted":
    check guestChangeActions("stopped") == @["set_resources", "resize_disk", "set_options", "snapshot_create",
                                             "backup_now", "clone", "snapshot_rollback", "snapshot_delete",
                                             "delete"]
    check "delete" notin guestChangeActions("running")
    check "snapshot_create" in guestChangeActions("running")
    check guestChangeActions("unknown").len == 0

  test "labels and destructive changes are named the way the server names them":
    check changeActionLabel("set_resources") == "CPU and memory"
    check changeActionLabel("snapshot_rollback") == "Roll back"
    check changeActionLabel("delete") == "Delete guest"
    for action in ["delete", "snapshot_delete", "snapshot_rollback", "backup_restore"]:
      check changeIsDestructive(action)
    for action in ["set_resources", "snapshot_create", "backup_now", "clone", "start"]:
      check not changeIsDestructive(action)

  test "a change carries only its own typed fields":
    let resources = proxmoxChangePayload("pve-b", 102, "set_resources", submission,
                                         %*{"cores": 2, "memory_mib": 256})
    check resources == %*{"node": "pve-b", "vmid": 102, "action": "set_resources", "submission_id": submission,
                          "cores": 2, "memory_mib": 256}
    let snapshot = proxmoxChangePayload("pve-b", 102, "snapshot_create", submission, %*{"snapshot": "before"})
    check snapshot["snapshot"] == %"before"
    check proxmoxChangePayload("pve-b", 102, "delete", submission, newJObject()) ==
      %*{"node": "pve-b", "vmid": 102, "action": "delete", "submission_id": submission}

  test "a change with a missing, extra or mistyped field is refused before it is sent":
    for (action, fields) in [("set_resources", newJObject()),
                             ("set_resources", %*{"cores": "2"}),
                             ("resize_disk", %*{"disk": "rootfs"}),
                             ("snapshot_create", %*{"snapshot": "before", "vmid": 9}),
                             ("clone", %*{"name": "x", "full": "yes"}),
                             ("delete", %*{"purge": true})]:
      expect ValueError:
        discard proxmoxChangePayload("pve-b", 102, action, submission, fields)

  test "a saved change parses, and a destructive one names the guest to type":
    var node = action()
    node["action"] = %"delete"
    node["name"] = %"janus-lab"
    node["destructive"] = %true
    let parsed = parseProxmoxAction(node)
    check parsed.action == "delete" and parsed.destructive
    check parsed.name == "janus-lab"
    check proxmoxActionLabel(parsed.action) == "Delete guest"
    check proxmoxActionLabel("start") == "Start"

  test "the decision sends the typed name only for a destructive approval":
    check proxmoxDecisionPayload(approve = true, confirmName = "janus-lab") == %*{"confirm_name": "janus-lab"}
    check proxmoxDecisionPayload(approve = true, confirmName = "") == newJObject()
    check proxmoxDecisionPayload(approve = false, confirmName = "janus-lab") == newJObject()

suite "New guests from the dashboard (23 Nov 2026: database create was chat-only)":
  const submission = "6f1c2a4e-1b2c-4d3e-8f9a-0b1c2d3e4f5a"

  test "a new guest names the node, never a source guest, and only its own fields":
    let database = proxmoxNewGuestPayload("pve-b", "database_create", submission,
                                          %*{"engine": "postgresql", "version": "17-alpine", "hostname": "db-orders"})
    check database == %*{"node": "pve-b", "action": "database_create", "submission_id": submission,
                         "engine": "postgresql", "version": "17-alpine", "hostname": "db-orders"}
    check not database.hasKey("vmid")
    let container = proxmoxNewGuestPayload("pve-b", "create", submission,
                                           %*{"hostname": "lab-3", "template": "local:vztmpl/alpine.tar.xz",
                                              "cores": 1, "memory_mib": 256, "disk_gib": 2, "storage": "local-lvm"})
    check container["template"] == %"local:vztmpl/alpine.tar.xz" and not container.hasKey("vmid")
    check "database_create" in newGuestChanges
    check changeActionLabel("database_create") == "Create database"

  test "a database without a hostname is sent without one (1 Dec 2026: Janus names it)":
    let unnamed = proxmoxNewGuestPayload("pve-b", "database_create", submission,
                                         %*{"engine": "postgresql", "version": "17-alpine"})
    check unnamed == %*{"node": "pve-b", "action": "database_create", "submission_id": submission,
                        "engine": "postgresql", "version": "17-alpine"}
    check not unnamed.hasKey("hostname")

  test "a plan, a password, a missing field or a guest action is refused before it is sent":
    for (action, fields) in [("database_create", %*{"engine": "postgresql", "hostname": "db"}),
                             ("database_create", %*{"version": "17-alpine", "hostname": "db"}),
                             ("database_create", %*{"engine": "postgresql", "version": "17-alpine",
                                                    "hostname": "db", "plan": {"vmid": 1}}),
                             ("database_create", %*{"engine": "postgresql", "version": "17-alpine",
                                                    "hostname": "db", "password": "x"}),
                             ("database_create", %*{"engine": 5, "version": "17-alpine", "hostname": "db"}),
                             ("start", newJObject()),
                             ("delete", newJObject())]:
      expect ValueError:
        discard proxmoxNewGuestPayload("pve-b", action, submission, fields)

  test "a finished database create reports its health and address":
    var node = action("succeeded")
    node["action"] = %"database_create"
    node["vmid"] = %993
    node["name"] = %"db-orders"
    node["health"] = %"accepting_connections"
    node["address"] = %"10.77.0.21"
    node["port"] = %5432
    node["engine"] = %"postgresql"
    let parsed = parseProxmoxAction(node)
    check parsed.action == "database_create" and parsed.health == "accepting_connections"
    check parsed.address == "10.77.0.21" and parsed.port == 5432 and parsed.engine == "postgresql"
    check proxmoxActionLabel(parsed.action) == "Create database"
    check databaseHealthLabel("accepting_connections") == "Accepting connections"
    check databaseHealthLabel("not_answering") == "Not answering yet"
    for bad in [("health", %"fine"), ("port", %"5432"), ("port", %0), ("address", %5)]:
      var broken = node.copy
      broken[bad[0]] = bad[1]
      expect ValueError:
        discard parseProxmoxAction(broken)


suite "VM profiles and official images from the dashboard (1 Dec 2026: owner decisions)":
  const submission = "6f1c2a4e-1b2c-4d3e-8f9a-0b1c2d3e4f5b"

  test "a profile VM names the node and its profile only; Janus freezes the rest":
    let vm = proxmoxNewGuestPayload("pve-b", "vm_create", submission, %*{"profile": "network-dash"})
    check vm == %*{"node": "pve-b", "action": "vm_create", "submission_id": submission, "profile": "network-dash"}
    check not vm.hasKey("vmid")
    check newGuestChanges == ["create", "backup_restore", "database_create", "vm_create"]
    check changeActionLabel("vm_create") == "Create VM"
    check vmProfiles == ["ai-server", "ci-build", "network-dash", "pentest"]

  test "an image download names the node and one catalogue image, never a guest":
    let image = proxmoxNewGuestPayload("pve-b", "image_download", submission, %*{"image": "opnsense-26.7"})
    check image == %*{"node": "pve-b", "action": "image_download", "submission_id": submission,
                      "image": "opnsense-26.7"}
    check changeActionLabel("image_download") == "Download image"
    check officialImages == ["fedora-cloud-45", "ubuntu-26.04-cloud", "opnsense-26.7", "kali-2026.3-installer"]

  test "a URL, a checksum, a plan or an unknown profile is refused before it is sent":
    for (action, fields) in [("vm_create", %*{"profile": "windows"}),
                             ("vm_create", newJObject()),
                             ("vm_create", %*{"profile": "ai-server", "plan": {"vmid": 1}}),
                             ("vm_create", %*{"profile": "ai-server", "address": "10.77.0.120"}),
                             ("image_download", %*{"image": "debian-13"}),
                             ("image_download", %*{"image": "opnsense-26.7", "url": "https://example.com/x.iso"}),
                             ("image_download", %*{"image": "opnsense-26.7", "checksum": "00"}),
                             ("image_download", newJObject())]:
      expect ValueError:
        discard proxmoxNewGuestPayload("pve-b", action, submission, fields)

  test "an image download has no guest; every other action still needs one":
    var node = action("waiting_approval")
    node["action"] = %"image_download"
    node["vmid"] = newJNull()
    node["type"] = newJNull()
    node["name"] = %"opnsense-26.7"
    let parsed = parseProxmoxAction(node)
    check parsed.vmid == 0 and parsed.name == "opnsense-26.7"
    check proxmoxActionLabel(parsed.action) == "Download image"
    var guestless = action("waiting_approval")
    guestless["vmid"] = newJNull()
    expect ValueError:
      discard parseProxmoxAction(guestless)
    var vm = action("succeeded")
    vm["action"] = %"vm_create"
    vm["vmid"] = %101
    vm["type"] = %"qemu"
    check parseProxmoxAction(vm).vmid == 101
