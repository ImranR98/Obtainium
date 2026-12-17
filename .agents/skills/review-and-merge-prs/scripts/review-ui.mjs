#!/usr/bin/env node
// PR-review entry point for the shared review UI.
import { runServer } from '../../../shared/review-ui/server.mjs'

runServer({
    modeId: 'pr',
    argv: process.argv.slice(2),
    programName: 'review-ui.mjs',
}).catch((e) => {
    console.error(e.message)
    process.exit(1)
})
