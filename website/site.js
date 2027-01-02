const demo = document.querySelector('#windows-panel .demo')
const controls = document.querySelector('.controls')
const windows = [...demo.querySelectorAll('.window')]
const promptText = demo.querySelector('code')
let focused
let zen
let histories

// Use a 1600 × 900 point display. Each window keeps its own stack of frames.
function resetDemo() {
  focused = 1
  zen = false
  histories = [
    [{ x: 880, y: 135, width: 640, height: 630 }],
    [{ x: 0, y: 0, width: 800, height: 900 }],
  ]
  promptText.textContent = 'winch snap left'
  render()
}

function nextFrame(command, frame) {
  const { x, y, width, height } = frame
  switch (command) {
    case 'snap left': return { x: 0, y: 0, width: 800, height: 900 }
    case 'snap right': return { x: 800, y: 0, width: 800, height: 900 }
    case 'snap fill': return { x: 0, y: 0, width: 1600, height: 900 }
    case 'geometry -x 10% -y 10% -w 80% -h 80%': return { x: 160, y: 90, width: 1280, height: 720 }
    case 'geometry -right 20 -bottom 20 -w 800 -h 600': return { x: 780, y: 280, width: 800, height: 600 }
    case 'move center': return { ...frame, x: (1600 - width) / 2, y: (900 - height) / 2 }
    case 'move edge left': return { ...frame, x: 0 }
    case 'move edge right': return { ...frame, x: 1600 - width }
  }
  const [action, axis, , step] = command.split(' ')
  const delta = Number(step) * (action === 'grow' ? 1 : -1)
  if (axis === 'horizontal') {
    const newWidth = Math.max(480, Math.min(1600, width + delta))
    const left = Math.max(0, Math.min(1600 - newWidth, x + (width - newWidth) / 2))
    return { ...frame, x: left, width: newWidth }
  }
  const newHeight = Math.max(360, Math.min(900, height + delta))
  const top = Math.max(0, Math.min(900 - newHeight, y + (height - newHeight) / 2))
  return { ...frame, y: top, height: newHeight }
}

// With two windows, either direction can cycle a stack. Otherwise use the
// other window's center or an edge extending beyond the focused window.
function canFocus(command, current, other) {
  if (zen) return false
  if (command === 'focus last') return true

  const right = current.x + current.width
  const otherRight = other.x + other.width
  const overlapWidth = Math.max(0, Math.min(right, otherRight) - Math.max(current.x, other.x))
  const overlapHeight = Math.max(0, Math.min(current.y + current.height, other.y + other.height) - Math.max(current.y, other.y))
  const largerArea = Math.max(current.width * current.height, other.width * other.height)
  if (overlapWidth * overlapHeight >= 0.9 * largerArea) return true

  const offset = other.x + other.width / 2 - (current.x + current.width / 2)
  if (command === 'focus left') return offset < 0 || other.x < current.x
  return offset > 0 || otherRight > right
}

function positionWindow(element, frame, active, isolated) {
  element.classList.toggle('active', active)
  element.hidden = isolated && !active
  Object.assign(element.style, {
    left: frame.x / 16 + '%', top: frame.y / 9 + '%',
    width: frame.width / 16 + '%', height: frame.height / 9 + '%',
  })
}

function render() {
  windows.forEach((element, index) => {
    positionWindow(element, histories[index].at(-1), index === focused, zen)
  })

  const history = histories[focused]
  const current = history.at(-1)
  for (const button of controls.querySelectorAll('[data-command]')) {
    const command = button.dataset.command
    if (command === 'zen') {
      button.setAttribute('aria-pressed', String(zen))
    } else if (command.startsWith('focus ')) {
      button.disabled = !canFocus(command, current, histories[1 - focused].at(-1))
    } else if (command === 'undo') {
      button.disabled = history.length === 1
    } else {
      const preset = command.startsWith('snap ') || command.startsWith('geometry ')
      button.classList.toggle('current', preset && promptText.textContent === 'winch ' + command)
      const next = nextFrame(command, current)
      button.disabled = Object.keys(current).every(key => current[key] === next[key])
    }
  }
}

controls.addEventListener('click', event => {
  const button = event.target.closest('button')
  if (!button) return
  if (button.classList.contains('reset')) return resetDemo()
  const command = button.dataset.command
  const history = histories[focused]
  switch (command) {
    case 'focus left':
    case 'focus right':
    case 'focus last':
      focused = 1 - focused
      break
    case 'zen':
      zen = !zen
      break
    case 'undo':
      history.pop()
      break
    default:
      history.push(nextFrame(command, history.at(-1)))
  }
  promptText.textContent = 'winch ' + command
  render()
})

resetDemo()
document.querySelector('.secondary').firstChild.textContent = 'Try the demo '
document.querySelector('#commands .label').textContent = 'Interactive demo'
document.querySelector('#commands h2').textContent = 'Try a command.'
controls.hidden = false

const tabs = document.querySelector('.demo-tabs')
const demoTabs = [...tabs.querySelectorAll('button')]
const windowPanel = document.querySelector('#windows-panel')
windowPanel.setAttribute('role', 'tabpanel')
windowPanel.setAttribute('aria-labelledby', 'windows-tab')
tabs.hidden = false

const demoSection = document.querySelector('#commands')
const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)')
let sectionTransition

function selectTab(selected) {
  if (selected.getAttribute('aria-selected') === 'true') return
  const previousTab = demoTabs.findIndex(tab => tab.getAttribute('aria-selected') === 'true')
  const previousHeight = demoSection.getBoundingClientRect().height
  sectionTransition?.cancel()
  for (const tab of demoTabs) {
    const active = tab === selected
    tab.tabIndex = active ? 0 : -1
    tab.setAttribute('aria-selected', String(active))
    document.getElementById(tab.getAttribute('aria-controls')).hidden = !active
  }
  selected.focus({ preventScroll: true })
  if (reducedMotion.matches) return

  const panel = document.getElementById(selected.getAttribute('aria-controls'))
  const offset = demoTabs.indexOf(selected) < previousTab ? -8 : 8
  panel.animate([
    { opacity: 0, transform: `translateX(${offset}px)` },
    { opacity: 1, transform: 'translateX(0)' },
  ], { duration: 200, easing: 'ease-out' })
  sectionTransition = demoSection.animate([
    { height: previousHeight + 'px', overflow: 'clip' },
    { height: demoSection.offsetHeight + 'px', overflow: 'clip' },
  ], { duration: 240, easing: 'ease-out' })
}

for (const tab of demoTabs) {
  tab.addEventListener('click', () => selectTab(tab))
}
tabs.addEventListener('keydown', event => {
  if (event.key === 'ArrowLeft' || event.key === 'ArrowRight') {
    event.preventDefault()
    const step = event.key === 'ArrowRight' ? 1 : -1
    selectTab(demoTabs[(demoTabs.indexOf(event.target) + step + demoTabs.length) % demoTabs.length])
  }
})

const picker = document.querySelector('#switcher-panel')
const search = picker.querySelector('#window-search')
const allSpaces = picker.querySelector('#all-spaces')
const styles = picker.querySelectorAll('[data-style]')
const matches = picker.querySelector('#matches')
const selection = picker.querySelector('#selection')
const actions = picker.querySelector('#picker-actions')
const reopen = picker.querySelector('#reopen')

const samples = [
  { app: 'Terminal', title: 'winch', icon: '>_', art: 'shell', space: 1 },
  { app: 'TextEdit', title: 'README.md', icon: 'T', art: 'paper', space: 1 },
  { app: 'Safari', title: 'Winch docs', icon: 'S', art: 'web', space: 1 },
  { app: 'Finder', title: 'Projects', icon: 'F', art: 'files', space: 1 },
  { app: 'Xcode', title: 'main.swift', alias: 'editor', icon: 'X', art: 'editor', space: 2 },
  { app: 'Terminal', title: 'swift test', alias: 'build', icon: '>_', art: 'shell', space: 2 },
]
let front = samples[0]
let results = []
let cursor = 0
let style = 'thumbnails'

function highlight(index) {
  if (!results.length) return
  cursor = (index + results.length) % results.length
  const item = results[cursor]
  for (const card of matches.children) {
    card.classList.toggle('highlight', card === matches.children[cursor])
  }
  selection.textContent = item.app + ' · ' + item.title + ' · Space ' + item.space
}

function showPicker() {
  const words = search.value.toLowerCase().trim().split(/\s+/)
  results = samples.filter(item => {
    const name = [item.app, item.title, item.alias].join(' ').toLowerCase()
    return (allSpaces.checked || item.space === front.space) && words.every(word => name.includes(word))
  })
  matches.className = style
  matches.replaceChildren()
  actions.hidden = false
  reopen.hidden = true
  for (const button of actions.children) {
    button.disabled = results.length < (button.id === 'choose-window' ? 1 : 2)
  }
  for (const item of results) {
    const card = document.createElement('button')
    const description = [item.app, item.title]
    card.className = item.art
    const preview = document.createElement('span')
    preview.className = 'mini'
    preview.textContent = item.icon
    const label = document.createElement('span')
    label.textContent = style === 'list' ? item.app + ' · ' + item.title : item.title
    if (item.space !== front.space) {
      const badge = document.createElement('span')
      badge.className = 'space-number'
      badge.textContent = item.space
      label.append(badge)
      description.push('desktop ' + item.space)
    }
    card.append(preview, label)
    if (item.alias) {
      const alias = document.createElement('code')
      alias.textContent = item.alias
      card.append(alias)
      description.push('alias ' + item.alias)
    }
    card.setAttribute('aria-label', description.join(', '))
    card.addEventListener('click', () => closePicker(item))
    matches.append(card)
  }
  if (results.length) highlight(0)
  else selection.textContent = 'No matching windows'
  picker.querySelector('.prompt code').textContent = 'winch-switch'
    + (allSpaces.checked ? ' -desktop=all' : '')
    + (style === 'thumbnails' ? '' : ' -style=' + style)
}

function closePicker(item) {
  if (!item) return
  front = item
  samples.splice(samples.indexOf(item), 1)
  samples.unshift(item)
  search.value = ''
  actions.hidden = true
  reopen.hidden = false
  matches.className = 'chosen ' + item.art
  const preview = document.createElement('span')
  preview.className = 'mini'
  preview.textContent = item.icon
  matches.replaceChildren(preview)
  selection.textContent = 'Focused · ' + item.app + ' · ' + item.title + ' · Space ' + item.space
  reopen.focus({ preventScroll: true })
}

for (const button of styles) {
  button.addEventListener('click', () => {
    style = button.dataset.style
    for (const option of styles) option.setAttribute('aria-pressed', String(option === button))
    showPicker()
  })
}
allSpaces.addEventListener('change', showPicker)
search.addEventListener('input', showPicker)
reopen.addEventListener('click', () => {
  showPicker()
  search.focus({ preventScroll: true })
})
picker.querySelector('#previous-window').addEventListener('click', () => highlight(cursor - 1))
picker.querySelector('#next-window').addEventListener('click', () => highlight(cursor + 1))
picker.querySelector('#choose-window').addEventListener('click', () => closePicker(results[cursor]))
search.addEventListener('keydown', event => {
  if (event.isComposing || event.metaKey || event.ctrlKey || event.altKey) return
  const columns = style === 'list' ? 1 : 3
  const steps = { ArrowDown: columns, ArrowUp: -columns, ArrowRight: 1, ArrowLeft: -1 }
  if (!reopen.hidden) {
    if (event.key !== 'Enter' && !(event.key in steps)) return
    showPicker()
    event.preventDefault()
    return
  }
  if (event.key === 'Enter') closePicker(results[cursor])
  else if (event.key === 'Escape') closePicker(front)
  else if (event.key in steps) {
    if (search.value && ['ArrowLeft', 'ArrowRight'].includes(event.key)) return
    highlight(cursor + (search.value ? Math.sign(steps[event.key]) : steps[event.key]))
  } else return
  event.preventDefault()
})
showPicker()

// Simulate the bindings locally so macOS and browser shortcuts stay available.
const hotkeys = document.querySelector('#hotkeys-panel')
const bindings = [...hotkeys.querySelectorAll('[data-binding]')]
const shortcutPicker = hotkeys.querySelector('#shortcut-picker')
const choices = [...shortcutPicker.children]
const shortcutWindows = hotkeys.querySelectorAll('.window')
const switchBinding = hotkeys.querySelector('[aria-controls="shortcut-picker"]')
const bindingPreview = hotkeys.querySelector('.binding-preview')
const undoBinding = hotkeys.querySelector('[data-binding$="winch undo"]')
const shortcutHistory = [
  [{ x: 0, y: 0, width: 800, height: 900 }],
  [{ x: 880, y: 135, width: 640, height: 630 }],
]
let target = 0
let isolated = false

function updateShortcuts() {
  shortcutWindows.forEach((element, index) => {
    positionWindow(element, shortcutHistory[index].at(-1), index === target, isolated)
  })
  undoBinding.disabled = shortcutHistory[target].length === 1
  switchBinding.setAttribute('aria-expanded', String(!shortcutPicker.hidden))
  bindingPreview.querySelector('small').textContent = shortcutPicker.hidden
    ? 'Focused · ' + choices[target].textContent + (isolated ? ' · Zen' : '')
    : 'Choose a window · Esc to cancel'
}

function runBinding(button) {
  const [, command] = button.dataset.binding.split(' : ')
  for (const binding of bindings) binding.classList.toggle('current', binding === button)
  bindingPreview.querySelector('code').textContent = button.dataset.binding
  shortcutPicker.hidden = command !== 'winch-switch'
  if (command === 'winch-switch') {
    choices[1 - target].focus({ preventScroll: true })
  } else if (command === 'winch focus last') {
    target = 1 - target
  } else if (command === 'winch zen') {
    isolated = !isolated
    for (const binding of bindings) {
      if (binding === switchBinding || binding.dataset.binding.endsWith('winch focus last')) {
        binding.disabled = isolated
      }
    }
  } else if (command === 'winch undo') {
    shortcutHistory[target].pop()
  } else {
    const history = shortcutHistory[target]
    const current = history.at(-1)
    const next = nextFrame(command.slice('winch '.length), current)
    if (Object.keys(current).some(key => current[key] !== next[key])) history.push(next)
  }
  updateShortcuts()
}

function dismissShortcutPicker(index) {
  target = index
  shortcutPicker.hidden = true
  updateShortcuts()
  switchBinding.focus({ preventScroll: true })
}

for (const binding of bindings) binding.addEventListener('click', () => runBinding(binding))
choices.forEach((choice, index) => {
  choice.addEventListener('click', () => dismissShortcutPicker(index))
})
shortcutPicker.addEventListener('keydown', event => {
  if (event.key === 'Escape') dismissShortcutPicker(target)
  else if (event.key === 'ArrowLeft' || event.key === 'ArrowRight') {
    event.preventDefault()
    choices[1 - choices.indexOf(event.target)].focus()
  }
})
runBinding(hotkeys.querySelector('[data-binding$="snap left"]'))

// Filter the sample list locally. Only the final pipeline goes to the clipboard.
const filters = document.querySelector('#pipes .filters')
const rows = document.querySelectorAll('#pipes .rows > div')
filters.hidden = false
for (const button of filters.children) {
  button.addEventListener('click', () => {
    for (const option of filters.children) option.setAttribute('aria-pressed', String(option === button))
    const ids = []
    for (const row of rows) {
      const [id, app] = row.children
      const matched = app.textContent.toLowerCase().includes(button.textContent.toLowerCase())
      row.classList.toggle('matched', matched)
      if (matched) ids.push(id.textContent)
    }
    const query = 'winch find -app ' + button.textContent
    document.querySelector('#query').textContent = query
    document.querySelector('#ids').textContent = ids.join('\n')
    document.querySelector('#pipes .snippet span').textContent = query
    document.querySelector('#pipes .snippet button').textContent = 'Copy'
  })
}
