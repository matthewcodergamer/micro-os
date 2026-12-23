#!/usr/bin/env node
import { runImport } from "../lib/import.js"
import { openSink } from "../lib/sink.js"
import { openSource } from "../lib/source.js"

const [from, to] = process.argv.slice(2)
if (!to) {
  console.error("usage: import.js shop.json report.json")
  process.exit(2)
}
openSource(from, (error, source) => {
  if (error) {
    console.error(error.message)
    process.exit(1)
  }
  runImport({ source, sink: openSink(to) }, (error, report) => {
    if (error) {
      console.error(error.message)
      process.exit(1)
    }
    console.log(`${report.orders.length} orders, ${report.failed.length} failed`)
  })
})
