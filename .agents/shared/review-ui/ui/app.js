import { h, renderProse, formatWhen } from './dom.js'

const els = {
    title: document.getElementById('app-title'),
    subtitle: document.getElementById('app-subtitle'),
    progressText: document.getElementById('progress-text'),
    progressBar: document.getElementById('progress-bar'),
    progressTrack: document.querySelector('.progress-track'),
    submittedBadge: document.getElementById('submitted-badge'),
    saveStatus: document.getElementById('save-status'),
    saveBtn: document.getElementById('save-btn'),
    submitBtn: document.getElementById('submit-btn'),
    search: document.getElementById('search-input'),
    hideDecided: document.getElementById('hide-decided'),
    nextUndecided: document.getElementById('next-undecided'),
    nav: document.getElementById('items-nav'),
    content: document.getElementById('content'),
    toast: document.getElementById('toast'),
    modal: document.getElementById('modal'),
    modalTitle: document.getElementById('modal-title'),
    modalBody: document.getElementById('modal-body'),
    modalActions: document.getElementById('modal-actions'),
    modalClose: document.getElementById('modal-close'),
    scopeBtn: document.getElementById('scope-btn'),
    scopeSummary: document.getElementById('scope-summary'),
}

let bundle = null
let modeModule = null
let state = { decisions: {}, savedAt: null, submittedAt: null }
let selectedNumber = null
let searchQuery = ''
let hideDecided = false
let dirty = false
let saving = false
let toastTimer = null

function allItems() {
    return bundle?.items || []
}

function categoryById(id) {
    return bundle?.categories.find((category) => category.id === id)
}

function itemByNumber(number) {
    return allItems().find((item) => item.number === Number(number))
}

function decisionFor(number) {
    const key = String(number)
    if (!state.decisions[key]) state.decisions[key] = { choice: '', notes: '' }
    return state.decisions[key]
}

function selectedItem() {
    return selectedNumber == null ? null : itemByNumber(selectedNumber)
}

function choiceById(id) {
    return bundle?.choices.find((choice) => choice.id === id)
}

function isDecided(item) {
    const value = decisionFor(item.number)
    const hasNotes = Boolean((value.notes || '').trim())
    if (value.choice) {
        return !choiceById(value.choice)?.requiresNotes || hasNotes
    }
    return hasNotes
}

function progressStats() {
    const items = allItems()
    const decided = items.filter(isDecided).length
    return {
        total: items.length,
        decided,
        percent: items.length ? Math.round((decided / items.length) * 100) : 0,
    }
}

function showToast(message) {
    els.toast.textContent = message
    els.toast.hidden = false
    if (toastTimer) clearTimeout(toastTimer)
    toastTimer = setTimeout(() => {
        els.toast.hidden = true
    }, 2800)
}

async function copyText(text) {
    try {
        await navigator.clipboard.writeText(text)
        showToast('Copied to clipboard')
    } catch {
        showToast('Could not copy to clipboard')
    }
}

async function fetchJson(url, options) {
    const response = await fetch(url, options)
    let payload = null
    try {
        payload = await response.json()
    } catch {
        payload = null
    }
    if (!response.ok) {
        throw new Error(payload?.error || `Request failed (${response.status})`)
    }
    return payload
}

function normalizeDecisionMap(raw) {
    const decisions = {}
    for (const item of allItems()) {
        const existing = raw?.[String(item.number)] || {}
        decisions[String(item.number)] = {
            choice: typeof existing.choice === 'string' ? existing.choice : '',
            notes: typeof existing.notes === 'string' ? existing.notes : '',
        }
    }
    return decisions
}

function setDirty(value) {
    dirty = value
    updateSaveUi()
}

function updateSaveUi() {
    const progress = progressStats()
    els.progressText.textContent = `${progress.decided} / ${progress.total} decided`
    els.progressBar.style.width = `${progress.percent}%`
    els.progressTrack.setAttribute('aria-valuenow', String(progress.percent))
    els.submittedBadge.hidden = !state.submittedAt
    if (state.submittedAt) {
        els.submittedBadge.title = `Final decisions submitted ${new Date(state.submittedAt).toLocaleString()}`
    }
    els.submitBtn.textContent = state.submittedAt ? 'Resubmit decisions' : 'Final submit'
    els.saveBtn.disabled = saving
    els.saveBtn.textContent = saving ? 'Saving…' : 'Save answers'
    els.saveStatus.classList.remove('dirty', 'saved')
    if (dirty) {
        els.saveStatus.textContent = state.submittedAt ? 'Unsaved changes since submission' : 'Unsaved changes'
        els.saveStatus.classList.add('dirty')
    } else if (state.savedAt) {
        els.saveStatus.textContent = `Saved ${formatWhen(state.savedAt)}`
        els.saveStatus.classList.add('saved')
    } else {
        els.saveStatus.textContent = 'Not saved yet'
    }
}

function scrollNavItemIntoView(number) {
    const row = els.nav.querySelector(`[data-nav-num="${number}"]`)
    row?.scrollIntoView({ block: 'nearest' })
}

function renderHeader() {
    const meta = bundle.meta || {}
    els.title.textContent = meta.title || bundle.modeLabel || 'Review'
    els.subtitle.textContent = meta.subtitle || `${allItems().length} ${bundle.itemNounPlural || 'items'} in scope`
    const metaSummary = meta.scopeSummary
    const fallbackSummary = `${allItems().length} ${bundle.itemNounPlural || 'items'}${
        meta.releaseTag ? ` · ${meta.releaseTag} scope` : ''
    }`
    els.scopeSummary.textContent = metaSummary || fallbackSummary
    document.title = meta.title || bundle.modeLabel || 'Review'
}

function openScopeModal() {
    const meta = bundle.meta || {}
    const body = []
    if (meta.verificationNote) body.push(h('p', { text: meta.verificationNote }))
    const facts = Array.isArray(meta.facts)
        ? meta.facts
        : [
              [
                  'Release',
                  meta.releaseTag ? `${meta.releaseTag} (published ${meta.releasePublishedAt || 'unknown'})` : null,
              ],
              ['Main reviewed', meta.mainSha || null],
              ['Included', `${allItems().length} ${bundle.itemNounPlural || 'items'}`],
          ]
              .filter(([, value]) => value)
              .map(([label, value]) => ({ label, value }))
    if (facts.length) {
        const list = h('div', { class: 'summary-list' })
        for (const fact of facts) {
            const label = Array.isArray(fact) ? fact[0] : fact.label
            const value = Array.isArray(fact) ? fact[1] : fact.value
            if (!value) continue
            list.append(h('div', { class: 'summary-row' }, [h('span', { text: label }), h('strong', { text: value })]))
        }
        body.push(list)
    }
    if (meta.excluded?.length) {
        body.push(
            h('p', {
                text: `Excluded from this batch (${meta.releaseTag || 'scope'}):`,
            }),
        )
        const exclusions = h('div', { class: 'summary-list' })
        for (const entry of meta.excluded) {
            exclusions.append(
                h('div', { class: 'summary-row' }, [
                    h('span', { text: `#${entry.number} ${entry.title} (@${entry.author || 'unknown'})` }),
                    h('strong', { text: entry.reason }),
                ]),
            )
        }
        body.push(exclusions)
    }
    openModal({
        title: 'Scope & method',
        body,
        actions: [h('button', { class: 'btn btn-primary', type: 'button', onClick: closeModal, text: 'Close' })],
    })
}

function matchesSearch(item) {
    if (!searchQuery) return true
    const category = categoryById(item.category)
    const haystack = [
        item.number,
        item.title,
        item.author,
        item.authorName,
        category?.title,
        item.statusLabel,
        item.categoryTitle,
        item.summary,
        item.assessment,
        item.opinion,
        item.recommendation,
        item.importance?.level,
        item.importance?.label,
        ...(item.labels || []),
        ...(item.queues || []),
    ]
        .filter(Boolean)
        .join(' ')
        .toLowerCase()
    return searchQuery
        .toLowerCase()
        .split(/\s+/)
        .every((term) => haystack.includes(term))
}

function visibleItems() {
    const items = allItems()
    return items.filter((item) => {
        if (!matchesSearch(item)) return false
        if (hideDecided && isDecided(item) && item.number !== selectedNumber) return false
        return true
    })
}

function decisionBadge(item) {
    const value = decisionFor(item.number)
    if (!isDecided(item)) return null
    const choice = choiceById(value.choice)
    const label = choice ? choice.label : 'Notes only'
    const tone = choice?.tone || 'custom'
    return h('span', {
        class: 'nav-item-decision',
        dataset: { tone },
        title: label,
        text: label,
    })
}

function renderNav() {
    const scrollTop = els.nav.scrollTop
    els.nav.replaceChildren()
    const visible = visibleItems()
    const visibleNums = new Set(visible.map((item) => item.number))
    let anyVisible = false
    for (const category of bundle.categories) {
        const categoryItems = allItems().filter((item) => item.category === category.id)
        if (!categoryItems.length) continue
        const shown = categoryItems.filter((item) => visibleNums.has(item.number))
        if (!shown.length) continue
        anyVisible = true
        const decidedCount = categoryItems.filter(isDecided).length
        const section = h('section', { class: 'nav-category' })
        section.append(
            h('div', { class: 'nav-category-head' }, [
                h('span', { class: `cat-dot ${category.id}`, style: category.color ? `background:${category.color}` : null }),
                h('span', { class: 'nav-category-title', text: category.title || category.id }),
                h('span', { class: 'nav-category-count', text: `${decidedCount}/${categoryItems.length}` }),
            ]),
        )
        if (category.description) {
            section.append(h('p', { class: 'nav-category-desc', text: category.description }))
        }
        for (const item of shown) {
            const selected = item.number === selectedNumber
            const subtitle =
                modeModule?.sidebarMeta?.(item) ??
                `${item.author ? `@${item.author}` : 'Unknown author'}${item.statusLabel ? ` · ${item.statusLabel}` : ''}`
            const statusStyle = category.color ? `background:${category.color}` : null
            const button = h(
                'button',
                {
                    type: 'button',
                    class: `nav-item${selected ? ' selected' : ''}`,
                    dataset: { navNum: String(item.number) },
                    'aria-current': selected ? 'true' : null,
                    onClick: () => selectItem(item.number),
                },
                [
                    h('span', { class: 'nav-item-rail' }),
                    h('span', { class: 'nav-item-body' }, [
                        h('span', { class: 'nav-item-top' }, [
                            h('span', {
                                class: 'nav-item-num',
                                text: `#${item.number}`,
                            }),
                            h('span', {
                                class: `nav-item-status ${item.status || ''}`,
                                style: statusStyle,
                                title: item.statusLabel || item.categoryTitle || item.status || '',
                            }),
                            decisionBadge(item),
                        ]),
                        h('span', { class: 'nav-item-title', text: item.title }),
                        h('span', { class: 'nav-item-meta', text: subtitle }),
                    ]),
                ],
            )
            section.append(button)
        }
        els.nav.append(section)
    }
    if (!anyVisible) {
        els.nav.append(h('div', { class: 'nav-empty', text: 'No items match this filter.' }))
    }
    els.nav.scrollTop = scrollTop
}

function renderDecisionCard(item) {
    const copy = modeModule?.decisionCopy || {}
    const value = decisionFor(item.number)
    const card = h('section', { class: 'card decision-card' })
    const body = h('div', { class: 'card-pad' })
    const hintChoice = item.recommendedAction ? choiceById(item.recommendedAction) : null
    const top = h('div', { class: 'decision-top' }, [
        h('div', {}, [
            h('h3', { text: copy.title || 'Your decision' }),
            h('p', {
                class: 'decision-sub',
                text:
                    copy.subtitle ||
                    'Choose a decision and/or write your own instructions. Save drafts whenever you like; final submit is separate.',
            }),
        ]),
    ])
    if (hintChoice) {
        top.append(
            h('div', {
                class: 'recommend-hint',
                title: item.recommendation || '',
                text: `Suggested: ${hintChoice.label}`,
            }),
        )
    }
    body.append(top)

    const select = h('select', { class: 'select', id: `decision-select-${item.number}` })
    select.append(h('option', { value: '', text: 'Choose a decision…' }))
    for (const choice of bundle.choices) {
        const option = h('option', { value: choice.id, text: choice.label })
        if (value.choice === choice.id) option.selected = true
        select.append(option)
    }
    const textarea = h('textarea', {
        class: 'textarea',
        id: `decision-notes-${item.number}`,
        rows: 3,
        placeholder: copy.notesPlaceholder || 'Add your own instructions, caveats, or a custom decision…',
    })
    textarea.value = value.notes || ''

    const currentLine = h('span', { class: 'decision-current' })
    const updateCurrentLine = () => {
        const current = decisionFor(item.number)
        const choice = choiceById(current.choice)
        const bits = []
        if (choice) bits.push(choice.label)
        if (current.notes.trim()) bits.push('notes added')
        currentLine.textContent = bits.length ? `Current: ${bits.join(' + ')}` : 'Undecided'
    }
    updateCurrentLine()

    select.addEventListener('change', () => {
        value.choice = select.value
        setDirty(true)
        updateCurrentLine()
        updateProgressAndNavBadge(item.number)
        if (chooseRequiresNotes(select.value)) textarea.focus()
    })

    textarea.addEventListener('input', () => {
        value.notes = textarea.value
        setDirty(true)
        updateCurrentLine()
        updateProgressAndNavBadge(item.number)
    })

    const grid = h('div', { class: 'decision-grid' }, [
        h('div', {}, [
            h('label', { class: 'field-label', for: select.id, text: copy.selectLabel || 'Decision' }),
            select,
            h('p', {
                class: 'decision-sub',
                style: 'margin-top:8px',
                text:
                    copy.selectHelp ||
                    'The menu choice is your action; freeform notes are always saved alongside it.',
            }),
        ]),
        h('div', {}, [
            h('label', { class: 'field-label', for: textarea.id, text: copy.notesLabel || 'Notes / custom instructions' }),
            textarea,
            h('p', {
                class: 'decision-sub',
                style: 'margin-top:8px',
                text:
                    copy.notesHelp ||
                    'If the decision does not fit a menu option, choose “Custom” here or just write it out.',
            }),
        ]),
    ])
    body.append(grid)
    body.append(
        h('div', { class: 'decision-foot' }, [
            currentLine,
            h('span', {
                text: copy.footerHint || 'Changes are kept in this browser until you click Save answers.',
            }),
        ]),
    )
    card.append(body)
    return card
}

function chooseRequiresNotes(choiceId) {
    return Boolean(choiceById(choiceId)?.requiresNotes)
}

function updateProgressAndNavBadge(number) {
    const item = itemByNumber(number)
    const row = els.nav.querySelector(`[data-nav-num="${number}"] .nav-item-top`)
    if (row && item) {
        const existing = row.querySelector('.nav-item-decision')
        const badge = decisionBadge(item)
        if (existing && badge) existing.replaceWith(badge)
        else if (existing && !badge) existing.remove()
        else if (!existing && badge) row.append(badge)
    }
    const progress = progressStats()
    els.progressText.textContent = `${progress.decided} / ${progress.total} decided`
    els.progressBar.style.width = `${progress.percent}%`
    els.progressTrack.setAttribute('aria-valuenow', String(progress.percent))
}

function renderDetail() {
    els.content.replaceChildren()
    const item = selectedItem()
    if (!item) {
        els.content.append(h('div', { class: 'empty-state', text: 'Select an item from the sidebar.' }))
        return
    }
    const category = categoryById(item.category)
    const context = { bundle, showToast, copyText, choiceById, itemByNumber }
    const detail = h('article', { class: 'detail' })

    const header = h('header', { class: 'item-header' })
    const badges = h('div', { class: 'item-badges' })
    badges.append(h('span', { class: 'pill category', text: category?.title || item.categoryTitle || item.category }))
    if (item.statusLabel) badges.append(h('span', { class: `pill ${item.status || ''}`, text: item.statusLabel }))
    const extraBadges = modeModule?.headerBadges?.(item, context)
    if (extraBadges) {
        for (const badge of Array.isArray(extraBadges) ? extraBadges : [extraBadges]) if (badge) badges.append(badge)
    }
    header.append(badges)
    header.append(h('h2', { text: item.title }))
    const meta = h('div', { class: 'item-meta' })
    const metaNodes = modeModule?.renderMeta?.(item, context)
    if (metaNodes) {
        for (const node of Array.isArray(metaNodes) ? metaNodes : [metaNodes]) if (node) meta.append(node)
    }
    header.append(meta)
    const headerExtras = modeModule?.renderHeaderExtras?.(item, context)
    if (headerExtras) {
        for (const node of Array.isArray(headerExtras) ? headerExtras : [headerExtras]) if (node) header.append(node)
    }
    detail.append(header)

    const alerts = modeModule?.renderAlerts?.(item, context)
    if (alerts) {
        for (const alert of Array.isArray(alerts) ? alerts : [alerts]) if (alert) detail.append(alert)
    }

    detail.append(renderDecisionCard(item))

    const sections = modeModule?.renderSections?.(item, context)
    if (sections) {
        for (const section of Array.isArray(sections) ? sections : [sections]) if (section) detail.append(section)
    }

    const index = allItems().findIndex((entry) => entry.number === item.number)
    const prev = index > 0 ? allItems()[index - 1] : null
    const next = index >= 0 && index < allItems().length - 1 ? allItems()[index + 1] : null
    const footer = h('div', { class: 'item-footer' }, [
        prev
            ? h('button', { class: 'btn btn-secondary', type: 'button', onClick: () => selectItem(prev.number) }, `← #${prev.number}`)
            : h('span'),
        next
            ? h('button', { class: 'btn btn-secondary', type: 'button', onClick: () => selectItem(next.number) }, `#${next.number} →`)
            : h('span'),
    ])
    detail.append(footer)
    els.content.append(detail)
}

function selectItem(number) {
    if (!itemByNumber(number)) return
    selectedNumber = Number(number)
    history.replaceState(null, '', `#${number}`)
    renderNav()
    renderDetail()
    els.content.scrollTop = 0
    scrollNavItemIntoView(number)
    requestAnimationFrame(() => els.content.focus({ preventScroll: true }))
}

function nextUndecided() {
    const items = allItems()
    if (!items.length) return
    const startIndex = items.findIndex((item) => item.number === selectedNumber)
    for (let offset = 1; offset <= items.length; offset++) {
        const item = items[(startIndex + offset + items.length) % items.length]
        if (!isDecided(item)) {
            selectItem(item.number)
            return
        }
    }
    showToast(`Every ${bundle.itemNoun || 'item'} has a decision.`)
}

function collectDecisions() {
    const decisions = {}
    for (const item of allItems()) {
        const value = decisionFor(item.number)
        decisions[String(item.number)] = { choice: value.choice || '', notes: value.notes || '' }
    }
    return decisions
}

async function saveAnswers({ silent = false } = {}) {
    if (saving) return false
    saving = true
    updateSaveUi()
    try {
        const result = await fetchJson('/api/save', {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({ decisions: collectDecisions() }),
        })
        state.savedAt = result.savedAt
        if (result.submittedAt) state.submittedAt = result.submittedAt
        setDirty(false)
        if (!silent) showToast('Answers saved')
        return true
    } catch (error) {
        showToast(`Could not save: ${error.message}`)
        return false
    } finally {
        saving = false
        updateSaveUi()
    }
}

function closeModal() {
    if (els.modal.open) els.modal.close()
}

function openModal({ title, body, actions }) {
    els.modalTitle.textContent = title
    els.modalBody.replaceChildren()
    els.modalActions.replaceChildren()
    const nodes = Array.isArray(body) ? body : [body]
    for (const node of nodes) {
        if (node) els.modalBody.append(node instanceof Node ? node : h('p', { text: node }))
    }
    for (const action of actions || []) {
        els.modalActions.append(action)
    }
    if (!els.modal.open) els.modal.showModal()
}

function validateForSubmit() {
    const missing = []
    const missingNotes = []
    for (const item of allItems()) {
        const value = decisionFor(item.number)
        const hasNotes = Boolean((value.notes || '').trim())
        if (!value.choice && !hasNotes) missing.push(item.number)
        else if (value.choice && choiceById(value.choice)?.requiresNotes && !hasNotes) missingNotes.push(item.number)
    }
    return { missing, missingNotes }
}

function showMissingModal(missing, missingNotes) {
    const plural = bundle.itemNounPlural || 'items'
    const singular = bundle.itemNoun || 'item'
    const body = []
    if (missing.length) {
        body.push(
            h('p', {
                text: `${missing.length} ${missing.length === 1 ? singular : plural} still need a decision (or freeform notes) before final submission:`,
            }),
        )
        const list = h('div', { class: 'missing-list' })
        for (const number of missing) {
            const item = itemByNumber(number)
            list.append(
                h('button', {
                    type: 'button',
                    class: 'missing-chip',
                    text: `#${number}`,
                    title: item?.title || '',
                    onClick: () => {
                        closeModal()
                        selectItem(number)
                    },
                }),
            )
        }
        body.push(list)
    }
    if (missingNotes.length) {
        body.push(
            h('p', {
                text: `These items use a choice that requires notes, but the notes box is empty: ${missingNotes
                    .map((n) => `#${n}`)
                    .join(', ')}`,
            }),
        )
    }
    openModal({
        title: 'Some decisions are missing',
        body,
        actions: [h('button', { class: 'btn btn-primary', type: 'button', onClick: closeModal, text: 'Back to review' })],
    })
}

function submitSummary() {
    const counts = new Map()
    for (const item of allItems()) {
        const value = decisionFor(item.number)
        const key = value.choice || 'notes-only'
        counts.set(key, (counts.get(key) || 0) + 1)
    }
    const list = h('div', { class: 'summary-list' })
    for (const [key, count] of counts) {
        const label = choiceById(key)?.label || (key === 'notes-only' ? 'Notes only (no menu choice)' : key)
        list.append(h('div', { class: 'summary-row' }, [h('span', { text: label }), h('strong', { text: String(count) })]))
    }
    return list
}

function openSubmitModal() {
    const { missing, missingNotes } = validateForSubmit()
    if (missing.length || missingNotes.length) {
        showMissingModal(missing, missingNotes)
        return
    }
    const plural = bundle.itemNounPlural || 'items'
    const submitButton = h('button', {
        class: 'btn btn-primary',
        type: 'button',
        text: 'Submit final decisions',
    })
    submitButton.addEventListener('click', async () => {
        submitButton.disabled = true
        submitButton.textContent = 'Submitting…'
        try {
            const result = await fetchJson('/api/submit', {
                method: 'POST',
                headers: { 'content-type': 'application/json' },
                body: JSON.stringify({ decisions: collectDecisions() }),
            })
            state.submittedAt = result.submittedAt
            state.savedAt = result.submittedAt
            setDirty(false)
            closeModal()
            updateSaveUi()
            renderNav()
            if (selectedNumber != null) renderDetail()
            showToast(`Final decisions submitted — the agent can now build the final plan.`)
        } catch (error) {
            submitButton.disabled = false
            submitButton.textContent = 'Submit final decisions'
            showToast(`Could not submit: ${error.message}`)
        }
    })
    const body = [
        h('p', {
            text: `You have a decision for all ${allItems().length} ${plural}. Submitting writes the final decisions file for the agent to act on.`,
        }),
        h('p', { text: 'You can still edit and resubmit afterwards if you change your mind.' }),
        submitSummary(),
    ]
    openModal({
        title: 'Submit final decisions?',
        body,
        actions: [
            h('button', { class: 'btn btn-secondary', type: 'button', onClick: closeModal, text: 'Cancel' }),
            submitButton,
        ],
    })
}

function bindEvents() {
    els.search.addEventListener('input', () => {
        searchQuery = els.search.value.trim()
        renderNav()
    })
    els.hideDecided.addEventListener('change', () => {
        hideDecided = els.hideDecided.checked
        renderNav()
    })
    els.nextUndecided.addEventListener('click', nextUndecided)
    els.scopeBtn.addEventListener('click', openScopeModal)
    els.saveBtn.addEventListener('click', () => saveAnswers())
    els.submitBtn.addEventListener('click', openSubmitModal)
    els.modalClose.addEventListener('click', closeModal)
    els.modal.addEventListener('click', (event) => {
        if (event.target === els.modal) closeModal()
    })
    window.addEventListener('keydown', (event) => {
        if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 's') {
            event.preventDefault()
            saveAnswers()
        }
    })
    window.addEventListener('beforeunload', (event) => {
        if (dirty) {
            event.preventDefault()
            event.returnValue = ''
        }
    })
    window.addEventListener('hashchange', () => {
        const num = Number(location.hash.replace(/^#/, ''))
        if (Number.isInteger(num) && itemByNumber(num) && num !== selectedNumber) {
            selectedNumber = num
            renderNav()
            renderDetail()
        }
    })
}

async function init() {
    bindEvents()
    try {
        const [bundlePayload, statePayload] = await Promise.all([
            fetchJson('/api/bundle'),
            fetchJson('/api/state'),
        ])
        bundle = bundlePayload
        const imported = await import(`/modes/${bundle.mode || 'pr'}.js`)
        modeModule = imported.default || imported
        state = {
            decisions: normalizeDecisionMap(statePayload.state?.decisions),
            savedAt: statePayload.state?.savedAt || null,
            submittedAt: statePayload.state?.submittedAt || null,
        }
        renderHeader()
        const hashNum = Number(location.hash.replace(/^#/, ''))
        const initial =
            (Number.isInteger(hashNum) && itemByNumber(hashNum)) ||
            allItems().find((item) => !isDecided(item)) ||
            allItems()[0]
        selectedNumber = initial ? initial.number : null
        if (selectedNumber) history.replaceState(null, '', `#${selectedNumber}`)
        renderNav()
        renderDetail()
        updateSaveUi()
    } catch (error) {
        els.content.replaceChildren(
            h('div', { class: 'empty-state' }, [
                h('strong', { text: 'Could not load the review bundle' }),
                h('p', { text: error.message }),
            ]),
        )
    }
}

init()
