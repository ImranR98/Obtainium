export function h(tag, attrs = {}, children = []) {
    const node = document.createElement(tag)
    for (const [key, value] of Object.entries(attrs)) {
        if (value === null || value === undefined || value === false) continue
        if (key === 'class') node.className = value
        else if (key === 'dataset') Object.assign(node.dataset, value)
        else if (key === 'text') node.textContent = value
        else if (key.startsWith('on') && typeof value === 'function') {
            node.addEventListener(key.slice(2).toLowerCase(), value)
        } else if (value === true) node.setAttribute(key, '')
        else node.setAttribute(key, String(value))
    }
    const list = Array.isArray(children) ? children : [children]
    for (const child of list) {
        if (child === null || child === undefined || child === false) continue
        node.append(child instanceof Node ? child : document.createTextNode(String(child)))
    }
    return node
}

export function appendInline(parent, text) {
    const raw = String(text ?? '')
    const pattern = /(\*\*[^*]+\*\*|`[^`]+`|\*[^*]+\*)/g
    let last = 0
    for (const match of raw.matchAll(pattern)) {
        if (match.index > last) parent.append(raw.slice(last, match.index))
        const token = match[0]
        if (token.startsWith('**')) {
            parent.append(h('strong', { text: token.slice(2, -2) }))
        } else if (token.startsWith('`')) {
            parent.append(h('code', { text: token.slice(1, -1) }))
        } else {
            parent.append(h('em', { text: token.slice(1, -1) }))
        }
        last = match.index + token.length
    }
    if (last < raw.length) parent.append(raw.slice(last))
}

export function renderProse(container, text) {
    const paragraphs = String(text ?? '').split(/\n{2,}/)
    for (const paragraph of paragraphs) {
        if (!paragraph.trim()) continue
        const p = h('p')
        const lines = paragraph.split('\n')
        lines.forEach((line, index) => {
            if (index > 0) p.append(h('br'))
            appendInline(p, line)
        })
        container.append(p)
    }
}

export function formatWhen(iso) {
    if (!iso) return ''
    const date = new Date(iso)
    if (Number.isNaN(date.getTime())) return iso
    const now = new Date()
    const sameDay = date.toDateString() === now.toDateString()
    const time = date.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })
    return sameDay ? time : `${date.toLocaleDateString([], { month: 'short', day: 'numeric' })}, ${time}`
}

export function renderQuoteList(quotes, title = 'Original text') {
    if (!quotes?.length) return null
    const card = h('section', { class: 'card' })
    const section = h('div', { class: 'section' })
    section.append(h('div', { class: 'section-title', text: title }))
    const list = h('div', { class: 'quotes' })
    for (const quote of quotes) {
        const box = h('div', { class: 'quote' })
        box.append(h('div', { class: 'quote-text', text: quote.text }))
        if (quote.source) box.append(h('div', { class: 'quote-source', text: quote.source }))
        list.append(box)
    }
    section.append(list)
    card.append(section)
    return card
}

export function renderCheckList(items, { title, concern = false } = {}) {
    if (!items?.length) return null
    const card = h('section', { class: 'card' })
    const section = h('div', { class: 'section' })
    if (title) section.append(h('div', { class: 'section-title', text: title }))
    const list = h('ul', { class: concern ? 'concern-list' : 'check-list' })
    for (const item of items) {
        const entry = typeof item === 'string' ? { text: item } : item || {}
        if (concern) {
            list.append(h('li', { class: 'concern-item', text: entry.text || '' }))
            continue
        }
        const kind = entry.kind || statusIconClass(entry.text || '')
        list.append(
            h('li', { class: 'check-item' }, [
                h('span', { class: `check-mark ${kind}`, text: checkSymbol(kind) }),
                h('span', { text: entry.text || '' }),
            ]),
        )
    }
    section.append(list)
    card.append(section)
    return card
}

export function statusIconClass(text) {
    const value = String(text).toLowerCase()
    if (/(fail|error|blocker|regress|broken)/.test(value)) return 'fail'
    if (/(conflict|not gate-verified|no device|needs|missing|untested|caveat|minor|edge|not run|unverified)/.test(value)) {
        return 'warn'
    }
    if (/(pass|clean|verified|test|docs|merged|present|confirmed)/.test(value)) return 'check'
    return 'neutral'
}

export function checkSymbol(kind) {
    if (kind === 'fail') return '×'
    if (kind === 'warn') return '!'
    if (kind === 'check') return '✓'
    return '•'
}

export function renderAssessmentCard(opinion, recommendation) {
    if (!opinion && !recommendation) return null
    const card = h('section', { class: 'card assessment-card' })
    if (opinion) {
        const section = h('div', { class: 'section' })
        section.append(h('div', { class: 'section-title', text: 'My assessment' }))
        const prose = h('div', { class: 'prose' })
        renderProse(prose, opinion)
        section.append(prose)
        card.append(section)
    }
    if (recommendation) {
        const section = h('div', { class: 'section' })
        section.append(h('div', { class: 'section-title', text: 'What I recommend' }))
        const box = h('div', { class: 'recommendation-box' })
        box.append(h('div', { class: 'recommendation-icon', text: '→' }))
        const prose = h('div', { class: 'prose' })
        renderProse(prose, recommendation)
        box.append(prose)
        section.append(box)
        card.append(section)
    }
    if (!card.childNodes.length) return null
    return card
}
