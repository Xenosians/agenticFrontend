import std/[sets, unittest]
import karax/vdom
import ../src/components/icons

suite "Lucide icons (owner decision of 18 November: real icons instead of text glyphs)":
  test "every icon the app names exists and draws at least one shape":
    let names = toHashSet(iconNames())
    for name in ["chat", "search", "model-store", "store", "settings", "review", "plus", "automation",
                 "topology", "knowledge", "operations", "learning", "run-graph", "pin", "unpin", "rename", "close",
                 "more", "refresh", "chevron-right", "chevron-down", "send", "back", "check", "enter",
                 "new-chat", "panel-left", "panel", "user", "palette", "bell", "devices", "server"]:
      check name in names
      check icon(name).len > 0

  test "an icon is decorative, in the text colour, on the 24-unit grid":
    let node = icon("search")
    check node.kind == VNodeKind.svg
    check node.getAttr("aria-hidden") == "true"
    check node.getAttr("stroke") == "currentColor"
    check node.getAttr("fill") == "none"
    check node.getAttr("viewBox") == "0 0 24 24"
    check node.getAttr("width") == "16"
    # Karax keeps the class on the node itself, not among its attributes.
    check node.class == "icon icon-search"
    check icon("send", 20, "send-icon").class == "icon icon-send send-icon"

  test "an unknown name draws nothing instead of failing":
    check icon("no-such-icon").len == 0

  test "every shape is drawn with its own geometry (a line without coordinates draws nothing)":
    for name in iconNames():
      let node = icon(name)
      for index in 0 ..< node.len:
        let shape = node[index]
        case shape.kind
        of VNodeKind.line:
          check shape.getAttr("x1").len > 0 and shape.getAttr("y2").len > 0
        of VNodeKind.path:
          check shape.getAttr("d").len > 0
        of VNodeKind.circle:
          check shape.getAttr("r").len > 0
        of VNodeKind.rect:
          check shape.getAttr("width").len > 0
        of VNodeKind.polyline:
          check shape.getAttr("points").len > 0
        else: discard
    # The exclamation mark of the error icon: its two strokes.
    check icon("error")[1].getAttr("y1") == "8"
