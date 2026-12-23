// Where the report goes.
import fs from "node:fs"

export function openSink(path) {
  return {
    write(report, callback) {
      fs.writeFile(path, JSON.stringify(report, null, 2) + "\n", callback)
    },
  }
}
