// Where the report goes.
import fs from "node:fs/promises"

export function openSink(path) {
  return {
    async write(report) {
      await fs.writeFile(path, JSON.stringify(report, null, 2) + "\n")
    },
  }
}
