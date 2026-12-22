#!/usr/bin/env node
// Shared local web UI for skill review queues (PR review and issue triage).
import fs from 'node:fs'
import http from 'node:http'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const UI_DIR = path.resolve(__dirname, 'ui')
const MODES_DIR = path.resolve(__dirname, 'modes')

function loadJson(file, label) {
    if (!fs.existsSync(file)) throw new Error(`${label} not found: ${file}`)
    return JSON.parse(fs.readFileSync(file, 'utf8'))
}

function scanArg(argv, flag) {
    for (let i = 0; i < argv.length; i++) {
        if (argv[i] === flag) return argv[i + 1]
    }
    return null
}

async function loadMode(requestedMode) {
    if (!/^[a-z0-9-]+$/.test(requestedMode)) throw new Error(`Invalid mode: ${requestedMode}`)
    const modePath = path.join(MODES_DIR, `${requestedMode}.mjs`)
    if (!fs.existsSync(modePath)) throw new Error(`Unknown mode: ${requestedMode}`)
    const module = await import(pathToFileURL(modePath).href)
    if (!module.default) throw new Error(`Mode ${requestedMode} has no default export`)
    return module.default
}

function usage(opts, mode, defaultPaths, programName) {
    console.log(`Usage: node ${programName} [options]

Serves the shared interactive review UI in ${mode.label} mode and persists decisions to disk.

Options:
  --mode MODE       UI mode (default: ${mode.id}; available: pr, issue)
  --dir DIR         base directory for default facts/reviews/state/decisions paths
  --facts PATH      ${mode.factsLabel} JSON (aliases: --prs / --issues)
  --reviews PATH    assessments/judgments JSON (default: ${defaultPaths.reviews})
  --bundle PATH     prebuilt bundle JSON instead of --facts + --reviews
  --state PATH      draft answers file (default: ${defaultPaths.state})
  --decisions PATH  final submitted decisions file (default: ${defaultPaths.decisions})
  --host HOST       bind address (default: ${opts.host})
  --port PORT       listen port (default: ${opts.port}, 0 for a free port)
  --help, -h        show this help

Endpoints:
  GET  /api/bundle   merged review bundle
  GET  /api/state    saved draft state
  POST /api/save     save draft decisions
  POST /api/submit   validate and write final decisions JSON
`)
}

function parseArgs(argv, mode, defaultPaths, programName) {
    const opts = {
        facts: defaultPaths.facts,
        reviews: defaultPaths.reviews,
        bundle: '',
        state: defaultPaths.state,
        decisions: defaultPaths.decisions,
        host: '127.0.0.1',
        port: 8765,
        help: false,
    }
    for (let i = 0; i < argv.length; i++) {
        const arg = argv[i]
        const next = () => argv[++i]
        if (arg === '--mode') {
            next()
        } else if (arg === '--dir') {
            const dir = path.resolve(String(next()))
            opts.facts = path.join(dir, mode.fileNames.facts)
            opts.reviews = path.join(dir, mode.fileNames.reviews)
            opts.state = path.join(dir, mode.fileNames.state)
            opts.decisions = path.join(dir, mode.fileNames.decisions)
        } else if (arg === '--facts' || arg === '--prs' || arg === '--issues') opts.facts = path.resolve(String(next()))
        else if (arg === '--reviews') opts.reviews = path.resolve(String(next()))
        else if (arg === '--bundle') opts.bundle = path.resolve(String(next()))
        else if (arg === '--state') opts.state = path.resolve(String(next()))
        else if (arg === '--decisions') opts.decisions = path.resolve(String(next()))
        else if (arg === '--host') opts.host = String(next())
        else if (arg === '--port') opts.port = Number(next())
        else if (arg === '--help' || arg === '-h') opts.help = true
        else throw new Error(`Unknown argument: ${arg}`)
    }
    if (!Number.isInteger(opts.port) || opts.port < 0 || opts.port > 65535) {
        throw new Error(`Invalid port: ${opts.port}`)
    }
    return opts
}

function buildBundle(opts, mode) {
    if (opts.bundle) return loadJson(opts.bundle, 'Bundle')
    const facts = loadJson(opts.facts, mode.factsLabel)
    const reviews = loadJson(opts.reviews, 'Reviews')
    const bundle = mode.buildBundle({ facts, reviews })
    const choices = bundle.choices || mode.choices
    return {
        mode: mode.id,
        modeLabel: mode.label,
        itemNoun: mode.itemNoun,
        itemNounPlural: mode.itemNounPlural,
        ...bundle,
        choices,
        meta: {
            ...(bundle.meta || {}),
            ...(bundle.meta?.title ? {} : { title: mode.label }),
        },
    }
}

function defaultState() {
    return { version: 1, decisions: {}, savedAt: null, submittedAt: null }
}

function readState(opts) {
    if (!fs.existsSync(opts.state)) return defaultState()
    try {
        const state = JSON.parse(fs.readFileSync(opts.state, 'utf8'))
        return {
            ...defaultState(),
            ...state,
            decisions: state.decisions && typeof state.decisions === 'object' ? state.decisions : {},
        }
    } catch (e) {
        console.warn(`Could not read state file (${e.message}); starting empty.`)
        return defaultState()
    }
}

function writeJsonAtomic(file, data) {
    fs.mkdirSync(path.dirname(file), { recursive: true })
    const tmp = `${file}.${process.pid}.tmp`
    fs.writeFileSync(tmp, `${JSON.stringify(data, null, 2)}\n`)
    fs.renameSync(tmp, file)
}

function sanitizeDecisions(input, items, choices) {
    const allowedNumbers = new Set(items.map((item) => String(item.number)))
    const allowedChoices = new Set(choices.map((choice) => choice.id))
    if (!input || typeof input !== 'object' || Array.isArray(input)) {
        throw new Error('decisions must be an object')
    }
    const decisions = {}
    for (const [number, raw] of Object.entries(input)) {
        if (!allowedNumbers.has(number)) continue
        const value = raw && typeof raw === 'object' ? raw : {}
        const choice = typeof value.choice === 'string' ? value.choice : ''
        if (choice && !allowedChoices.has(choice)) {
            throw new Error(`#${number}: unknown choice "${choice}"`)
        }
        const notes = typeof value.notes === 'string' ? value.notes.slice(0, 20000) : ''
        if (choice || notes.trim()) decisions[number] = { choice, notes }
    }
    return decisions
}

function validateForSubmit(decisions, items, choices) {
    const choiceById = new Map(choices.map((choice) => [choice.id, choice]))
    const missing = []
    const missingNotes = []
    for (const item of items) {
        const value = decisions[String(item.number)] || {}
        const choice = value.choice || ''
        const hasNotes = Boolean((value.notes || '').trim())
        if (!choice && !hasNotes) {
            missing.push(item.number)
        } else if (choice && choiceById.get(choice)?.requiresNotes && !hasNotes) {
            missingNotes.push(item.number)
        }
    }
    return { missing, missingNotes }
}

function sendJson(res, status, payload) {
    const body = JSON.stringify(payload)
    res.writeHead(status, {
        'content-type': 'application/json; charset=utf-8',
        'cache-control': 'no-store',
        'content-length': Buffer.byteLength(body),
    })
    res.end(body)
}

function readBody(req) {
    return new Promise((resolve, reject) => {
        const chunks = []
        let size = 0
        req.on('data', (chunk) => {
            size += chunk.length
            if (size > 4 * 1024 * 1024) {
                reject(new Error('Request body too large'))
                req.destroy()
                return
            }
            chunks.push(chunk)
        })
        req.on('end', () => {
            try {
                resolve(chunks.length ? JSON.parse(Buffer.concat(chunks).toString('utf8')) : {})
            } catch (e) {
                reject(new Error(`Invalid JSON: ${e.message}`))
            }
        })
        req.on('error', reject)
    })
}

const MIME = {
    '.html': 'text/html; charset=utf-8',
    '.js': 'text/javascript; charset=utf-8',
    '.css': 'text/css; charset=utf-8',
    '.svg': 'image/svg+xml',
    '.json': 'application/json; charset=utf-8',
}

function serveStatic(res, file) {
    const resolved = path.resolve(UI_DIR, file)
    if (!resolved.startsWith(`${UI_DIR}${path.sep}`) || !fs.existsSync(resolved)) {
        res.writeHead(404, { 'content-type': 'text/plain; charset=utf-8' })
        res.end('Not found')
        return
    }
    res.writeHead(200, {
        'content-type': MIME[path.extname(resolved)] || 'application/octet-stream',
        'cache-control': 'no-store',
    })
    res.end(fs.readFileSync(resolved))
}

export async function runServer({ modeId = '', argv = process.argv.slice(2), programName = 'review-ui.mjs' } = {}) {
    const argvMode = scanArg(argv, '--mode')
    const requestedMode = modeId || argvMode || 'pr'
    if (modeId && argvMode && argvMode !== modeId) {
        console.error(`This entry point is fixed to mode "${modeId}" (got --mode ${argvMode}).`)
        process.exit(1)
    }
    const mode = await loadMode(requestedMode)
    const defaultRoot = mode.defaultRoot || '/tmp/opencode/obtainium-pr-review'
    const defaultPaths = {
        facts: path.join(defaultRoot, mode.fileNames.facts),
        reviews: path.join(defaultRoot, mode.fileNames.reviews),
        state: path.join(defaultRoot, mode.fileNames.state),
        decisions: path.join(defaultRoot, mode.fileNames.decisions),
    }
    let opts
    try {
        opts = parseArgs(argv, mode, defaultPaths, programName)
    } catch (e) {
        console.error(e.message)
        console.error('Run with --help for usage.')
        process.exit(1)
    }
    if (opts.help) {
        usage(opts, mode, defaultPaths, programName)
        return
    }

    const initialBundle = buildBundle(opts, mode)
    console.log(`Mode: ${mode.label} (${mode.id})`)
    console.log(`Loaded ${initialBundle.items.length} ${mode.itemNounPlural} in review.`)
    console.log(`Draft state: ${opts.state}`)
    console.log(`Final decisions: ${opts.decisions}`)

    const server = http.createServer(async (req, res) => {
        try {
            const requestUrl = new URL(req.url, `http://${req.headers.host || 'localhost'}`)
            const pathname = requestUrl.pathname
            if (pathname === '/api/bundle' && req.method === 'GET') {
                sendJson(res, 200, buildBundle(opts, mode))
                return
            }
            if (pathname === '/api/state' && req.method === 'GET') {
                sendJson(res, 200, { state: readState(opts) })
                return
            }
            if (pathname === '/api/save' && req.method === 'POST') {
                const body = await readBody(req)
                const bundle = buildBundle(opts, mode)
                const previous = readState(opts)
                const decisions = sanitizeDecisions(body.decisions, bundle.items, bundle.choices)
                const savedAt = new Date().toISOString()
                const state = {
                    version: 1,
                    decisions,
                    savedAt,
                    submittedAt: previous.submittedAt || null,
                }
                writeJsonAtomic(opts.state, state)
                sendJson(res, 200, { ok: true, savedAt, submittedAt: state.submittedAt })
                return
            }
            if (pathname === '/api/submit' && req.method === 'POST') {
                const body = await readBody(req)
                const bundle = buildBundle(opts, mode)
                const decisions = sanitizeDecisions(body.decisions, bundle.items, bundle.choices)
                const { missing, missingNotes } = validateForSubmit(
                    decisions,
                    bundle.items,
                    bundle.choices,
                )
                if (missing.length || missingNotes.length) {
                    sendJson(res, 400, {
                        error: `Every ${mode.itemNoun} needs a decision before final submission.`,
                        missing,
                        missingNotes,
                    })
                    return
                }
                const submittedAt = new Date().toISOString()
                const state = { version: 1, decisions, savedAt: submittedAt, submittedAt }
                writeJsonAtomic(opts.state, state)
                const payload = mode.buildDecisionsPayload(bundle, state, submittedAt)
                writeJsonAtomic(opts.decisions, payload)
                sendJson(res, 200, { ok: true, submittedAt, decisionsPath: opts.decisions })
                return
            }
            if (req.method !== 'GET' && req.method !== 'HEAD') {
                sendJson(res, 405, { error: 'Method not allowed' })
                return
            }
            const file = pathname === '/' ? 'index.html' : decodeURIComponent(pathname.slice(1))
            serveStatic(res, file)
        } catch (e) {
            console.error(e)
            sendJson(res, 500, { error: e.message || String(e) })
        }
    })

    server.on('error', (e) => {
        console.error(`Server error: ${e.message}`)
        process.exit(1)
    })

    await new Promise((resolve) => {
        server.listen(opts.port, opts.host, () => {
            const address = server.address()
            const port = typeof address === 'object' && address ? address.port : opts.port
            console.log(`Review UI ready at http://${opts.host}:${port}`)
            resolve()
        })
    })
    return server
}

const isDirectRun =
    process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)
if (isDirectRun) {
    runServer().catch((e) => {
        console.error(e.message)
        process.exit(1)
    })
}
