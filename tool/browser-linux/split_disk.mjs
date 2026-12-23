#!/usr/bin/env node
// Splits the software disk into the gzipped pieces the page streams.
//   node split_disk.mjs disk.sqfs build/web/linux/disk
// A piece is named after its contents, so one that did not change between
// two builds stays in people's browsers.
import fs from "node:fs"
import path from "node:path"
import zlib from "node:zlib"
import { createHash } from "node:crypto"
import { CHUNK } from "../../web/linux/machine.mjs"

const [disk, out] = process.argv.slice(2)
fs.mkdirSync(out, { recursive: true })
const fd = fs.openSync(disk, "r")
const bytes = fs.fstatSync(fd).size
const files = []
let packed = 0
for (let at = 0; at < bytes; at += CHUNK) {
  const piece = Buffer.alloc(Math.min(CHUNK, bytes - at))
  fs.readSync(fd, piece, 0, piece.length, at)
  if (at === 0) fs.writeFileSync(path.join(out, "first-0-512.bin"), piece.subarray(0, 512))
  const name = createHash("sha256").update(piece).digest("hex").slice(0, 16) + ".gz"
  const file = path.join(out, name)
  if (!fs.existsSync(file)) {
    const small = zlib.gzipSync(piece, { level: 9 })
    packed += small.length
    fs.writeFileSync(file, small)
  }
  files.push(name)
}
fs.writeFileSync(path.join(out, "disk.json"), JSON.stringify({ bytes, files }))
console.log(`${files.length} pieces, ${(bytes / 1e6).toFixed(0)} MB -> ${(packed / 1e6).toFixed(0)} MB`)
