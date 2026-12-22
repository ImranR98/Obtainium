export default {
    id: 'pr',
    label: 'PR review',
    itemNoun: 'PR',
    itemNounPlural: 'PRs',
    factsLabel: 'PR facts',
    defaultRoot: '/tmp/opencode/obtainium-pr-review',
    fileNames: {
        facts: 'prs.json',
        reviews: 'reviews.json',
        state: 'review-state.json',
        decisions: 'review-decisions.json',
    },
    choices: [
        {
            id: 'merge',
            label: 'Merge as-is',
            tone: 'merge',
            description: 'Merge the PR without further changes.',
        },
        {
            id: 'fix-merge',
            label: 'Fix in this pass, then merge',
            tone: 'fix',
            description: 'Apply mechanical fixes and/or the noted adjustments, verify, then merge.',
        },
        {
            id: 'merge-after-author',
            label: 'Author update required, then merge',
            tone: 'author',
            description: 'Leave open for the author to rebase/update; merge once it comes back.',
        },
        {
            id: 'request-changes',
            label: 'Request changes from author (leave open)',
            tone: 'changes',
            description: 'Leave open and tell the author what needs to change.',
        },
        {
            id: 'close',
            label: 'Close PR',
            tone: 'close',
            description: 'Close the PR with a reviewed comment.',
        },
        {
            id: 'hold',
            label: 'Hold / discuss later',
            tone: 'hold',
            description: 'No action now; keep open for further review or discussion.',
        },
        {
            id: 'custom',
            label: 'Custom — see my notes',
            tone: 'custom',
            requiresNotes: true,
            description: 'Use the freeform notes as the decision.',
        },
    ],
    buildBundle({ facts, reviews }) {
        const prsRaw = facts
        const prs = Array.isArray(prsRaw) ? prsRaw : prsRaw.prs || []
        const repo = prsRaw.repo || 'ImranR98/Obtainium'
        const categoryIds = new Set((reviews.categories || []).map((category) => category.id))
        const items = Object.entries(reviews.items || {})
            .map(([key, entry]) => {
                const number = Number(key)
                if (!Number.isInteger(number) || number <= 0) {
                    throw new Error(`Invalid PR number in reviews: ${key}`)
                }
                if (!categoryIds.has(entry.category)) {
                    throw new Error(`PR #${number}: unknown category "${entry.category}"`)
                }
                const pr = prs.find((candidate) => Number(candidate.number) === number) || {}
                const issues = pr.issues || {}
                const mapIssue = (issue) => ({
                    number: issue.number,
                    title: issue.title,
                    state: issue.state,
                    isPullRequest: issue.isPullRequest,
                    url: issue.isPullRequest
                        ? `https://github.com/${repo}/pull/${issue.number}`
                        : `https://github.com/${repo}/issues/${issue.number}`,
                })
                return {
                    number,
                    title: pr.title || entry.title || `PR #${number}`,
                    author: pr.author?.login || entry.author || '',
                    authorName: pr.author?.name || '',
                    url: pr.url || `https://github.com/${repo}/pull/${number}`,
                    state: pr.state || 'OPEN',
                    isDraft: Boolean(pr.isDraft),
                    baseRefName: pr.baseRefName || '',
                    additions: pr.additions ?? null,
                    deletions: pr.deletions ?? null,
                    changedFiles: pr.changedFiles ?? null,
                    headRefOid: pr.headRefOid || '',
                    maintainerCanModify: Boolean(pr.maintainerCanModify),
                    createdAt: pr.createdAt || '',
                    updatedAt: pr.updatedAt || '',
                    issues: {
                        closing: Array.isArray(issues.closing) ? issues.closing.map(mapIssue) : [],
                        mentions: Array.isArray(issues.mentions) ? issues.mentions.map(mapIssue) : [],
                    },
                    ...entry,
                }
            })
            .sort((a, b) => a.number - b.number)
        return {
            repo,
            meta: {
                title: 'Obtainium PR review',
                ...(reviews.scope || {}),
                generatedAt: new Date().toISOString(),
            },
            categories: reviews.categories || [],
            items,
        }
    },
    buildDecisionsPayload(bundle, state, submittedAt) {
        const choiceById = new Map(bundle.choices.map((choice) => [choice.id, choice]))
        const decisions = bundle.items.map((item) => {
            const value = state.decisions[String(item.number)] || { choice: '', notes: '' }
            const notes = (value.notes || '').trim()
            return {
                number: item.number,
                title: item.title,
                author: item.author,
                url: item.url,
                category: item.category,
                status: item.status,
                statusLabel: item.statusLabel || '',
                headRefOid: item.headRefOid,
                choice: value.choice,
                choiceLabel: choiceById.get(value.choice)?.label || (notes ? 'Notes only (no menu selection)' : ''),
                notes,
            }
        })
        const byChoice = {}
        for (const decision of decisions) {
            if (!decision.choice && !decision.notes) continue
            const key = decision.choice || 'notes-only'
            byChoice[key] = (byChoice[key] || 0) + 1
        }
        return {
            repo: bundle.repo,
            submittedAt,
            scope: bundle.meta,
            decisions: decisions.filter((decision) => decision.choice || decision.notes),
            summary: {
                total: decisions.filter((decision) => decision.choice || decision.notes).length,
                byChoice,
            },
        }
    },
}
