#!/usr/bin/env node
// Read-only collector for the issue-triage review UI.
// Fetches open issues from the "to check" and "needs follow up" queues into one facts JSON file.
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'

const MAX_BODY_CHARS = 20000
const MAX_COMMENT_CHARS = 8000

function parseArgs(argv) {
    const today = new Date().toISOString().slice(0, 10)
    const opts = {
        repo: '',
        dir: `/tmp/obtainium-triage/${today}`,
        out: '',
        limit: 100,
    }
    for (let i = 0; i < argv.length; i++) {
        const arg = argv[i]
        const next = () => argv[++i]
        if (arg === '--repo') opts.repo = String(next())
        else if (arg === '--dir') opts.dir = path.resolve(String(next()))
        else if (arg === '--out') opts.out = path.resolve(String(next()))
        else if (arg === '--limit') opts.limit = Math.max(1, Number(next()) || 100)
        else if (arg === '--help' || arg === '-h') {
            console.log(`Usage: node collect-issues.mjs [options]

Read-only: fetches open issues labeled "to check" and "needs follow up".

Options:
  --repo OWNER/REPO  repository slug (default: current gh repo)
  --dir DIR          output directory (default: /tmp/obtainium-triage/<YYYY-MM-DD>)
  --out PATH         output file (default: <dir>/issues.json)
  --limit N          max issues per queue (default: 100)
  --help, -h         show this help
`)
            process.exit(0)
        } else {
            console.error(`Unknown argument: ${arg}`)
            process.exit(1)
        }
    }
    if (!opts.repo) {
        opts.repo = execFileSync('gh', ['repo', 'view', '--json', 'nameWithOwner', '-q', '.nameWithOwner'], {
            encoding: 'utf8',
        }).trim()
    }
    opts.out = opts.out || path.join(opts.dir, 'issues.json')
    return opts
}

function fetchQueue(repo, label, limit) {
    const raw = execFileSync(
        'gh',
        [
            'issue',
            'list',
            '--repo',
            repo,
            '--label',
            label,
            '--state',
            'open',
            '--limit',
            String(limit),
            '--json',
            'number,title,body,author,createdAt,updatedAt,labels,comments,reactionGroups,url,state',
        ],
        { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 },
    )
    return JSON.parse(raw || '[]')
}

function truncate(text, max) {
    const value = String(text || '')
    if (value.length <= max) return { text: value, truncated: false }
    return { text: `${value.slice(0, max)}\n…[truncated]`, truncated: true }
}

function normalizeIssue(issue, queue, repo) {
    const plusOne = (issue.reactionGroups || [])
        .filter((group) => group.content === 'THUMBS_UP')
        .reduce((sum, group) => sum + (group.users?.totalCount || 0), 0)
    const body = truncate(issue.body, MAX_BODY_CHARS)
    const comments = (issue.comments || []).map((comment) => {
        const commentBody = truncate(comment.body, MAX_COMMENT_CHARS)
        return {
            author: comment.author?.login || '',
            authorAssociation: comment.authorAssociation || '',
            createdAt: comment.createdAt || '',
            body: commentBody.text,
            bodyTruncated: commentBody.truncated,
        }
    })
    return {
        number: issue.number,
        title: issue.title,
        state: issue.state || 'OPEN',
        url: issue.url || `https://github.com/${repo}/issues/${issue.number}`,
        author: { login: issue.author?.login || '', name: issue.author?.name || '' },
        createdAt: issue.createdAt || '',
        updatedAt: issue.updatedAt || '',
        labels: (issue.labels || []).map((label) => label.name).filter(Boolean),
        queues: [queue],
        body: body.text,
        bodyTruncated: body.truncated,
        comments,
        commentCount: comments.length,
        plusOneCount: plusOne,
    }
}

function main() {
    const opts = parseArgs(process.argv.slice(2))
    const queues = ['to check', 'needs follow up']
    const byNumber = new Map()
    for (const queue of queues) {
        for (const raw of fetchQueue(opts.repo, queue, opts.limit)) {
            const existing = byNumber.get(raw.number)
            if (existing) {
                if (!existing.queues.includes(queue)) existing.queues.push(queue)
                for (const label of (raw.labels || []).map((label) => label.name)) {
                    if (label && !existing.labels.includes(label)) existing.labels.push(label)
                }
                continue
            }
            byNumber.set(raw.number, normalizeIssue(raw, queue, opts.repo))
        }
    }
    const issues = [...byNumber.values()].sort((a, b) => a.number - b.number)
    const payload = {
        repo: opts.repo,
        generatedAt: new Date().toISOString(),
        queues,
        issues,
    }
    fs.mkdirSync(path.dirname(opts.out), { recursive: true })
    fs.writeFileSync(opts.out, `${JSON.stringify(payload, null, 2)}\n`)
    console.log(`Wrote ${issues.length} issues from ${queues.map((q) => `"${q}"`).join(' and ')} to ${opts.out}`)
}

main()
