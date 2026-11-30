#!/usr/bin/env node
// misty-think: a step-by-step thinking tool for OpenCode (MCP over stdio).
//
// It gives the model a place to think in explicit, numbered steps, revise an
// earlier step, branch into an alternative and keep going until the answer
// is verified, the same idea as the reference "sequential thinking" MCP
// server. It has no dependencies (only Node built-ins), so it starts
// instantly and works offline.
//
// Installed by Misty OS Settings > Smart Mode and removed when it is turned
// off.
import { createInterface } from "node:readline"

const TOOL = {
  name: "sequential_thinking",
  description: [
    "Think through a hard problem one step at a time before acting or answering.",
    "Use it for multi-step debugging, design decisions, unclear requirements,",
    "plans with many parts, and anything where a first idea may be wrong.",
    "Each call records one thought. You can:",
    "- raise or lower totalThoughts as you learn more;",
    "- revise an earlier thought (isRevision + revisesThought) when you find a mistake;",
    "- branch into an alternative (branchFromThought + branchId) and compare;",
    "- state a hypothesis, then test it against the evidence in a later thought.",
    "Keep nextThoughtNeeded true until you have a verified conclusion; then set",
    "it to false and act on the conclusion. Do not stop at the first plausible",
    "answer: check it against every requirement and look for what you missed.",
  ].join("\n"),
  inputSchema: {
    type: "object",
    properties: {
      thought: { type: "string", description: "This thinking step." },
      nextThoughtNeeded: { type: "boolean", description: "Whether another step is needed." },
      thoughtNumber: { type: "integer", minimum: 1, description: "Number of this step." },
      totalThoughts: { type: "integer", minimum: 1, description: "Current estimate of steps needed." },
      isRevision: { type: "boolean", description: "This step revises an earlier one." },
      revisesThought: { type: "integer", minimum: 1, description: "Which step is being revised." },
      branchFromThought: { type: "integer", minimum: 1, description: "Step this branch starts from." },
      branchId: { type: "string", description: "Name of this branch." },
      needsMoreThoughts: { type: "boolean", description: "More steps are needed than estimated." },
    },
    required: ["thought", "nextThoughtNeeded", "thoughtNumber", "totalThoughts"],
  },
}

const history = []
const branches = new Map()

function think(args) {
  const thought = typeof args?.thought === "string" ? args.thought.trim() : ""
  const thoughtNumber = Number.isInteger(args?.thoughtNumber) ? args.thoughtNumber : 0
  let totalThoughts = Number.isInteger(args?.totalThoughts) ? args.totalThoughts : 0
  if (!thought || thoughtNumber < 1 || totalThoughts < 1 || typeof args?.nextThoughtNeeded !== "boolean") {
    throw new Error("thought (text), thoughtNumber (>= 1), totalThoughts (>= 1) and nextThoughtNeeded (boolean) are required")
  }
  if (thoughtNumber > totalThoughts) totalThoughts = thoughtNumber
  const entry = { ...args, thought, thoughtNumber, totalThoughts }
  history.push(entry)
  if (history.length > 500) history.shift()
  if (entry.branchId && entry.branchFromThought) {
    const list = branches.get(entry.branchId) ?? []
    list.push(entry)
    branches.set(entry.branchId, list)
  }
  const label = entry.isRevision
    ? `revision of step ${entry.revisesThought ?? "?"}`
    : entry.branchId
      ? `branch ${entry.branchId} from step ${entry.branchFromThought ?? "?"}`
      : `step ${thoughtNumber} of ${totalThoughts}`
  process.stderr.write(`[misty-think] ${label}\n`)
  const reply = {
    thoughtNumber,
    totalThoughts,
    nextThoughtNeeded: args.nextThoughtNeeded,
    branches: [...branches.keys()],
    thoughtHistoryLength: history.length,
  }
  if (!args.nextThoughtNeeded) {
    reply.reminder =
      "Before acting: does the conclusion meet every requirement, and did you check it against real evidence (code, output, docs)?"
  }
  return JSON.stringify(reply, null, 2)
}

function send(message) {
  process.stdout.write(JSON.stringify(message) + "\n")
}

function handle(request) {
  const { id, method, params } = request
  const isRequest = id !== undefined && id !== null
  switch (method) {
    case "initialize":
      return send({
        jsonrpc: "2.0",
        id,
        result: {
          protocolVersion: params?.protocolVersion ?? "2025-06-18",
          capabilities: { tools: {} },
          serverInfo: { name: "misty-think", version: "1.0.0" },
        },
      })
    case "tools/list":
      return send({ jsonrpc: "2.0", id, result: { tools: [TOOL] } })
    case "tools/call": {
      if (params?.name !== TOOL.name) {
        return send({ jsonrpc: "2.0", id, error: { code: -32602, message: `Unknown tool: ${params?.name}` } })
      }
      try {
        return send({ jsonrpc: "2.0", id, result: { content: [{ type: "text", text: think(params.arguments ?? {}) }] } })
      } catch (error) {
        return send({
          jsonrpc: "2.0",
          id,
          result: { content: [{ type: "text", text: `Error: ${error.message}` }], isError: true },
        })
      }
    }
    case "ping":
      return send({ jsonrpc: "2.0", id, result: {} })
    default:
      if (isRequest) send({ jsonrpc: "2.0", id, error: { code: -32601, message: `Method not found: ${method}` } })
  }
}

createInterface({ input: process.stdin }).on("line", (line) => {
  if (!line.trim()) return
  let request
  try {
    request = JSON.parse(line)
  } catch {
    return send({ jsonrpc: "2.0", id: null, error: { code: -32700, message: "Parse error" } })
  }
  try {
    handle(request)
  } catch (error) {
    if (request?.id !== undefined) {
      send({ jsonrpc: "2.0", id: request.id, error: { code: -32603, message: String(error?.message ?? error) } })
    }
  }
})
