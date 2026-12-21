// Same contract as HeartRateZones in Apple/Health.swift, including fractional cutoffs.
function validBoundaries(values) {
  if (!Array.isArray(values) || !values.length) return false
  let previous = 0
  for (const value of values) {
    if (!Number.isFinite(value) || value <= previous) return false
    previous = value
  }
  return true
}

export function parseBoundaries(text) {
  if (typeof text !== 'string') return null
  const parts = text.trim().split(/\s*,\s*|\s+/)
  if (!parts.every(part => /^(?:\d+(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?$/i.test(part))) return null
  const values = parts.map(Number)
  return validBoundaries(values) ? values : null
}

export function zoneIndex(boundaries, bpm) {
  if (!validBoundaries(boundaries) || !Number.isFinite(bpm) || bpm <= 0) return null
  const next = boundaries.findIndex(bound => bpm < bound)
  return next < 0 ? boundaries.length : next
}

function range(boundaries, index) {
  if (index === 0) return `Below ${boundaries[0]} bpm`
  const low = boundaries[index - 1]
  return index === boundaries.length ? `${low} bpm and up` : `${low} to under ${boundaries[index]} bpm`
}

const lifetime = 60_000
const panels = new WeakMap()

// Call on each journal render, including pause, stage change and run removal.
// The run is read-only. Only the explicit boundaries have a storage representation.
export function renderZones(root, {storageKey, run, mode}) {
  const panel = panels.get(root)
  if (panel && panel.storageKey === storageKey && panel.run === run && panel.mode === mode) {
    panel.refresh()
    return
  }
  if (panel) {
    panel.destroy()
    panels.delete(root)
  }
  if (!run || typeof storageKey !== 'string' || !storageKey.trim()) return
  panels.set(root, {storageKey, run, mode, ...mount(root, 'zones.' + storageKey, run)})
}

function mount(root, key, run) {
  root.innerHTML = `<details class="sw-zones">
    <summary>Heart rate zones <span>Manual</span></summary>
    <form autocomplete="off" novalidate>
      <label for="zone-bounds">Zone boundaries (bpm)</label>
      <input id="zone-bounds" required spellcheck="false" aria-describedby="zone-help" aria-errormessage="zone-error">
      <p id="zone-help">Separate increasing values with commas. Each starts the next zone.</p>
      <p>Boundaries stay in this browser for this profile.</p>
      <div class="zone-row">
        <button class="primary">Save zones</button>
        <button type="button">Cancel</button>
      </div>
    </form>
    <section>
      <form autocomplete="off" novalidate>
        <label for="zone-bpm">Manual reading (bpm)</label>
        <div class="zone-row">
          <input id="zone-bpm" type="number" inputmode="decimal" step="any" required
            aria-describedby="zone-privacy" aria-errormessage="zone-error">
          <button class="primary">Show zone</button>
        </div>
      </form>
      <div role="status" aria-atomic="true"></div>
      <p id="zone-privacy">No live sensor. Readings clear after one minute and are never saved.</p>
    </section>
    <p role="alert" id="zone-error"></p>
    <div class="zone-row">
      <button type="button" class="zone-edit">Edit zones</button>
      <button type="button" class="zone-clear">Clear zones</button>
    </div>
  </details>`
  const details = root.firstElementChild
  const settings = details.querySelector('form')
  const current = details.querySelector('section')
  const manual = current.querySelector('form')
  const bounds = settings.querySelector('input')
  const cancel = settings.querySelector('[type=button]')
  const reading = manual.querySelector('input')
  const status = details.querySelector('[role=status]')
  const error = details.querySelector('[role=alert]')
  const edit = details.querySelector('.zone-edit')
  const clear = details.querySelector('.zone-clear')
  const controller = new AbortController()
  const {signal} = controller
  let boundaries, start, stage, enteredAt, timeout

  function resetError() {
    error.textContent = ''
    bounds.removeAttribute('aria-invalid')
    reading.removeAttribute('aria-invalid')
  }
  function invalid(field, message) {
    field.setAttribute('aria-invalid', 'true')
    error.textContent = message
    field.focus()
  }
  function clearResult(message = '') {
    clearTimeout(timeout)
    enteredAt = null
    status.textContent = message
  }
  function resetReading() {
    reading.value = ''
    clearResult(manual.hidden ? 'Resume the timer to enter a reading.' : '')
    if (reading.hasAttribute('aria-invalid')) resetError()
  }
  function expire() {
    clearResult('Reading expired. Enter a new reading to see your zone.')
  }
  function refresh() {
    const now = Date.now()
    const paused = !Number.isFinite(run.start) || run.start > now
    const nextStage = run.splits?.length
    if (start !== run.start || stage !== nextStage || manual.hidden !== paused) {
      start = run.start
      stage = nextStage
      manual.hidden = paused
      resetReading()
    } else if (enteredAt != null && (now < enteredAt || now - enteredAt >= lifetime)) {
      expire()
    }
  }
  function configure(editing) {
    resetError()
    resetReading()
    settings.hidden = !editing
    current.hidden = editing
    bounds.value = boundaries?.join(', ') ?? ''
    cancel.hidden = !boundaries
    edit.hidden = editing
    clear.hidden = editing
  }
  function load() {
    boundaries = null
    try {
      const raw = localStorage.getItem(key)
      if (raw !== null) {
        boundaries = JSON.parse(raw)
        if (!validBoundaries(boundaries)) throw new Error('Invalid boundaries')
      }
    } catch {
      boundaries = null
      configure(true)
      clear.hidden = false
      error.textContent = 'Could not load zones. Save new boundaries or clear them.'
      return
    }
    configure(!boundaries)
  }
  details.oninput = resetError
  settings.onsubmit = event => {
    event.preventDefault()
    if (settings.hidden || signal.aborted) return
    const values = parseBoundaries(bounds.value)
    if (!values) return invalid(bounds, 'Enter positive numbers from low to high, without repeats.')
    try {
      localStorage.setItem(key, JSON.stringify(values))
    } catch {
      error.textContent = 'Could not save zones. Check browser storage and try again.'
      return
    }
    boundaries = values
    configure(false)
    if (manual.hidden) edit.focus()
    else reading.focus()
  }
  edit.onclick = () => {
    configure(true)
    bounds.focus()
  }
  cancel.onclick = () => {
    configure(false)
    edit.focus()
  }
  clear.onclick = () => {
    if (signal.aborted) return
    resetReading()
    try {
      localStorage.removeItem(key)
    } catch {
      error.textContent = 'Could not clear zones. Check browser storage and try again.'
      return
    }
    boundaries = null
    configure(true)
    bounds.focus()
  }
  manual.onsubmit = event => {
    event.preventDefault()
    refresh()
    if (signal.aborted || !details.open || manual.hidden || !settings.hidden) return
    const bpm = reading.valueAsNumber
    const index = zoneIndex(boundaries, bpm)
    clearResult()
    if (index == null) return invalid(reading, 'Enter a positive number in bpm.')
    resetError()
    reading.value = ''
    enteredAt = Date.now()
    const zone = document.createElement('b')
    zone.textContent = `Zone ${index + 1} of ${boundaries.length + 1}`
    const source = document.createElement('span')
    source.textContent = `Manual · ${bpm} bpm at ${new Date(enteredAt).toLocaleTimeString()}`
    status.append(zone, ' ' + range(boundaries, index) + ' ', source)
    timeout = setTimeout(expire, lifetime)
  }

  // Recheck wall time after suspended tabs and drop point data before page caching.
  details.ontoggle = refresh
  document.addEventListener('visibilitychange', refresh, {signal})
  window.addEventListener('pagehide', resetReading, {signal})
  window.addEventListener('storage', event => {
    if (event.key === key || event.key === null) load()
  }, {signal})
  refresh()
  load()
  return {refresh, destroy() {
    controller.abort()
    resetReading()
    root.replaceChildren()
  }}
}
