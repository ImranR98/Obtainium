import { h, renderProse, formatWhen, checkSymbol, statusIconClass } from '../dom.js'

const RATING_LABELS = {
    complexity: 'PR complexity',
    addedComplexity: 'Added complexity',
    brittleness: 'Brittleness / bug surface',
    worthIt: 'Worth it?',
    quality: 'PR quality',
    standards: 'Meets app standards?',
}

const RATING_ORDER = [
    'complexity',
    'addedComplexity',
    'brittleness',
    'worthIt',
    'quality',
    'standards',
]

function issueChip(issue, prefix) {
    return h(
        'a',
        {
            class: 'issue-chip',
            href: issue.url,
            target: '_blank',
            rel: 'noopener noreferrer',
            title: `${issue.title} (${issue.state || 'unknown'})`,
        },
        [h('strong', { text: `${prefix} #${issue.number}` }), h('span', { text: issue.title || '' })],
    )
}

function ratingCard(key, rating) {
    const score = typeof rating.score === 'number' ? rating.score : null
    let tone = ''
    if (score !== null) {
        if (key === 'quality') tone = score >= 4 ? 'good' : score >= 3 ? 'mid' : 'high'
        else tone = score >= 4 ? 'high' : score >= 3 ? 'mid' : 'good'
    }
    const card = h('div', { class: `rating-card ${tone}` })
    card.append(
        h('div', { class: 'rating-head' }, [
            h('span', { class: 'rating-label', text: RATING_LABELS[key] || key }),
            h('span', { class: 'rating-value', text: rating.label || (score ? `${score}/5` : '') }),
        ]),
    )
    if (score !== null) {
        const dots = h('div', { class: 'rating-dots', 'aria-hidden': 'true' })
        for (let i = 1; i <= 5; i++) dots.append(h('span', { class: `rating-dot${i <= score ? ' on' : ''}` }))
        card.append(dots)
    }
    if (rating.note) card.append(h('div', { class: 'rating-note', text: rating.note }))
    return card
}

function renderRatings(item) {
    if (!item.ratings) return null
    const keys = RATING_ORDER.filter((key) => item.ratings[key])
    if (!keys.length) return null
    const card = h('section', { class: 'card' })
    const section = h('div', { class: 'section' })
    section.append(h('div', { class: 'section-title', text: 'Quality & risk assessment' }))
    const grid = h('div', { class: 'ratings-grid' })
    for (const key of keys) grid.append(ratingCard(key, item.ratings[key]))
    section.append(grid)
    card.append(section)
    return card
}

function renderQuotes(item) {
    if (!item.quotes?.length) return null
    const card = h('section', { class: 'card' })
    const section = h('div', { class: 'section' })
    section.append(h('div', { class: 'section-title', text: 'Original PR text' }))
    const quotes = h('div', { class: 'quotes' })
    for (const quote of item.quotes) {
        const box = h('div', { class: 'quote' })
        box.append(h('div', { class: 'quote-text', text: quote.text }))
        if (quote.source) box.append(h('div', { class: 'quote-source', text: quote.source }))
        quotes.append(box)
    }
    section.append(quotes)
    card.append(section)
    return card
}

function renderChecks(item) {
    if (!item.checks?.length && !item.concerns?.length) return null
    const card = h('section', { class: 'card' })
    const section = h('div', { class: 'section' })
    if (item.checks?.length) {
        section.append(h('div', { class: 'section-title', text: 'Verification & review facts' }))
        const list = h('ul', { class: 'check-list' })
        for (const check of item.checks) {
            const kind = statusIconClass(check)
            list.append(
                h('li', { class: 'check-item' }, [
                    h('span', { class: `check-mark ${kind}`, text: checkSymbol(kind) }),
                    h('span', { text: check }),
                ]),
            )
        }
        section.append(list)
    }
    if (item.concerns?.length) {
        const concernsSection = h('div', { class: 'section' })
        concernsSection.append(h('div', { class: 'section-title', text: 'Concerns / follow-ups' }))
        const list = h('ul', { class: 'concern-list' })
        for (const concern of item.concerns) list.append(h('li', { class: 'concern-item', text: concern }))
        concernsSection.append(list)
        if (item.checks?.length) {
            card.className = 'card two-col-sections'
            card.append(h('div', { class: 'two-col' }, [section, concernsSection]))
            return card
        }
        card.append(concernsSection)
        return card
    }
    card.append(section)
    return card
}

function renderAssessment(item) {
    if (!item.opinion && !item.recommendation) return null
    const card = h('section', { class: 'card assessment-card' })
    if (item.opinion) {
        const section = h('div', { class: 'section' })
        section.append(h('div', { class: 'section-title', text: 'My assessment' }))
        const prose = h('div', { class: 'prose' })
        renderProse(prose, item.opinion)
        section.append(prose)
        card.append(section)
    }
    if (item.recommendation) {
        const section = h('div', { class: 'section' })
        section.append(h('div', { class: 'section-title', text: 'What I recommend' }))
        const box = h('div', { class: 'recommendation-box' })
        box.append(h('div', { class: 'recommendation-icon', text: '→' }))
        const prose = h('div', { class: 'prose' })
        renderProse(prose, item.recommendation)
        box.append(prose)
        section.append(box)
        card.append(section)
    }
    if (!card.childNodes.length) return null
    return card
}

export default {
    decisionCopy: {
        title: 'Your decision',
        subtitle:
            'Choose a decision and/or write your own instructions. Save drafts whenever you like; final submit is separate.',
        selectLabel: 'Decision',
        notesLabel: 'Notes / custom instructions',
        notesPlaceholder: 'Add your own instructions, caveats, or a custom decision…',
        selectHelp: 'The menu choice is your action; freeform notes are always saved alongside it.',
        notesHelp: 'If the decision does not fit a menu option, choose “Custom” here or just write it out.',
        footerHint: 'Changes are kept in this browser until you click Save answers.',
    },
    sidebarMeta(item) {
        return `${item.author ? `@${item.author}` : 'Unknown author'}${item.statusLabel ? ` · ${item.statusLabel}` : ''}`
    },
    headerBadges(item) {
        const badges = []
        if (item.isDraft) badges.push(h('span', { class: 'pill needs-author', text: 'Draft' }))
        if (item.baseRefName && item.baseRefName !== 'main') {
            badges.push(h('span', { class: 'pill conflict', text: `Base: ${item.baseRefName}` }))
        }
        if (item.conflictsWith?.length) {
            badges.push(
                h('span', {
                    class: 'pill conflict',
                    text: `Conflicts with ${item.conflictsWith.map((n) => `#${n}`).join(', ')}`,
                }),
            )
        }
        return badges
    },
    renderMeta(item) {
        const meta = []
        meta.push(
            h(
                'a',
                { href: item.url, target: '_blank', rel: 'noopener noreferrer' },
                `PR #${item.number} on GitHub ↗`,
            ),
        )
        if (item.author) meta.push(h('span', { class: 'meta-dot', text: `@${item.author}` }))
        if (item.baseRefName) meta.push(h('span', { class: 'meta-dot', text: `base ${item.baseRefName}` }))
        if (item.additions != null && item.deletions != null) {
            meta.push(h('span', { class: 'meta-dot', text: `+${item.additions}/-${item.deletions}` }))
        }
        if (item.changedFiles != null) {
            meta.push(h('span', { class: 'meta-dot', text: `${item.changedFiles} ${item.changedFiles === 1 ? 'file' : 'files'}` }))
        }
        if (item.updatedAt) meta.push(h('span', { class: 'meta-dot', text: `updated ${formatWhen(item.updatedAt)}` }))
        if (item.isDraft) meta.push(h('span', { class: 'meta-dot', text: 'draft' }))
        return meta
    },
    renderHeaderExtras(item) {
        const closing = item.issues?.closing || []
        const mentions = (item.issues?.mentions || []).filter(
            (issue) => !closing.some((closed) => closed.number === issue.number),
        )
        if (!closing.length && !mentions.length) return []
        const chips = h('div', { class: 'issue-chips' })
        for (const issue of closing) chips.append(issueChip(issue, 'Closes'))
        for (const issue of mentions) chips.append(issueChip(issue, 'Mentions'))
        return [chips]
    },
    renderAlerts(item) {
        const overlapText = [item.overlap, item.mergeNotes].filter(Boolean).join(' ')
        if (!overlapText) return []
        const alert = h('div', { class: 'alert overlap' })
        alert.append(h('span', { text: '↔' }))
        const text = h('div')
        text.append(h('strong', { text: 'Overlap / merge order: ' }))
        text.append(overlapText)
        alert.append(text)
        return [alert]
    },
    renderSections(item) {
        const sections = []
        if (item.summary || item.context) {
            const card = h('section', { class: 'card' })
            if (item.summary) {
                const section = h('div', { class: 'section' })
                section.append(h('div', { class: 'section-title', text: 'What it is' }))
                const prose = h('div', { class: 'prose' })
                renderProse(prose, item.summary)
                section.append(prose)
                card.append(section)
            }
            if (item.context) {
                const section = h('div', { class: 'section' })
                section.append(h('div', { class: 'section-title', text: 'Context in Obtainium' }))
                const prose = h('div', { class: 'prose' })
                renderProse(prose, item.context)
                section.append(prose)
                card.append(section)
            }
            sections.push(card)
        }
        const ratings = renderRatings(item)
        if (ratings) sections.push(ratings)
        const quotes = renderQuotes(item)
        if (quotes) sections.push(quotes)
        const assessment = renderAssessment(item)
        if (assessment) sections.push(assessment)
        const checks = renderChecks(item)
        if (checks) sections.push(checks)
        return sections
    },
}
