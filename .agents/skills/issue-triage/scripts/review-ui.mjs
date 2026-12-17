#!/usr/bin/env node
// Issue-triage entry point for the shared review UI.
import { runServer } from '../../../shared/review-ui/server.mjs'

runServer({
    modeId: 'issue',
    argv: process.argv.slice(2),
    programName: 'review-ui.mjs',
}).catch((e) => {
    console.error(e.message)
    process.exit(1)
})
