// Tells the terminal what OpenCode is doing, as program status reports
// (OSC 7501), so Scry's sprites can act it out. OpenCode keeps its
// title fixed for a whole session, so without this the terminal can only
// see that a program is running.
//
// Install by copying into ~/.config/opencode/plugin/ (every project) or a
// project's .opencode/plugin/.
import { execFile } from "node:child_process"
import { writeFileSync } from "node:fs"

function report(state, fields = {}) {
  let text = `state=${state}:app=opencode`
  if (fields.kind) text += `:kind=${fields.kind}`
  if (fields.message) text += `:msg=${Buffer.from(fields.message).toString("base64")}`
  // The plugin's output is not the terminal's; /dev/tty is.
  try {
    writeFileSync("/dev/tty", `\x1b]7501;${text}\x1b\\`)
  } catch {}
}

// Which file it wrote, so two agents in one checkout are told apart. It
// goes through scry-ctl, which is on PATH in every pane.
function wrote(file) {
  if (!file || !process.env.SCRY_SOCKET) return
  execFile("scry-ctl", ["wrote", "--", file], () => {})
}

export const ScryStatus = async () => {
  report("idle")
  return {
    event: async ({ event }) => {
      switch (event.type) {
        case "session.status":
          if (event.properties?.status?.type === "busy") report("working")
          break
        case "file.edited":
          wrote(event.properties?.file)
          break
        case "permission.replied":
          report("working")
          break
        case "permission.asked":
          report("blocked", { kind: "permission", message: event.properties?.title })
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
