// Tells Scry on Windows what OpenCode is doing. The Mac's copy of this, in
// scripts/agents, writes to /dev/tty, which Windows does not have; this one
// goes through scry-status and scry-ctl, which are on PATH in every pane.
//
// Install by copying into ~/.config/opencode/plugin/ (every project) or a
// project's .opencode/plugin/.
import { execFile } from "node:child_process"

function run(program, args) {
  if (!process.env.SCRY_SOCKET) return
  execFile(program, args, { windowsHide: true }, () => {})
}

const report = (state, kind = "", message = "") => run("scry-status", [state, kind, "opencode", message])

export const ScryStatus = async () => {
  report("idle")
  return {
    event: async ({ event }) => {
      switch (event.type) {
        case "session.status":
          if (event.properties?.status?.type === "busy") report("working")
          break
        case "file.edited":
          if (event.properties?.file) run("scry-ctl", ["wrote", "--", event.properties.file])
          break
        case "permission.replied":
          report("working")
          break
        case "permission.asked":
          report("blocked", "permission", event.properties?.title ?? "")
          break
        case "session.idle":
          report("done")
          break
        case "session.error":
          report("error")
          break
      }
    },
  }
}
