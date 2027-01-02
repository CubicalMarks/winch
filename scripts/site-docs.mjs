import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

const read = path => readFileSync(path, 'utf8')
const check = process.argv.includes('--check')

function publish(path, contents) {
  if (!check) {
    writeFileSync(path, contents)
  } else if (!existsSync(path) || read(path) !== contents) {
    console.error(`${path} is out of date. Run make site-docs.`)
    process.exitCode = 1
  }
}

// Skip the README's centered project banner. The site supplies its own header.
const readme = read('README.md')
const start = readme.indexOf('\n## ')
if (start < 0) throw new Error('Missing README sections')
const licenseStart = readme.indexOf('\n## License')
if (licenseStart < start) throw new Error('Missing license section')
const hotkeys = read('docs/winch-hotkey.md').replace(/^## /gm, '### ')
const markdown = [
  readme.slice(start, licenseStart),
  hotkeys,
  readme.slice(licenseStart),
].join('\n\n')
// The marked CLI can exit before a large stdout pipe has drained on macOS.
const temp = mkdtempSync(join(tmpdir(), 'winch-docs-'))
let rendered
try {
  const output = join(temp, 'docs.html')
  execFileSync('npx', ['--yes', 'marked@15.0.12', '-o', output], { input: markdown })
  rendered = read(output)
} finally {
  rmSync(temp, { recursive: true })
}

const navigation = []
const ids = new Set()
function heading(title, level) {
  const id = title.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '')
  if (ids.has(id)) throw new Error('Duplicate documentation heading: ' + id)
  ids.add(id)
  if (title === 'Use') title = 'Window commands'
  navigation.push(`<a href="#${id}" class="level-${level}">${title}</a>`)
  return `<h${level} id="${id}"><a href="#${id}">${title}</a></h${level}>`
}

const license = read('LICENSE').trim().split(/\n\n+/).slice(1)
  .map(paragraph => '<p>' + paragraph.replaceAll('&', '&amp;').replaceAll('<', '&lt;') + '</p>')
  .join('\n')
const content = rendered
  .replace(/<h([123])>(.*?)<\/h\1>/g, (_, level, title) => heading(title, Math.max(2, Number(level))))
  .replace('<p><a href="LICENSE">MIT License</a></p>', () => '<h3>MIT License</h3>\n' + license)
  .replaceAll('href="docs/winch-hotkey.md#', 'href="#')
  .replaceAll('href="docs/winch-hotkey.md"', 'href="#winch-hotkey"')
  .replaceAll(/src="(?:\.\.\/)?website\//g, 'src="')
  .replaceAll('href="../README.md#', 'href="#')
  .replaceAll(/href="(?:docs\/)?examples\//g, 'download href="examples/')
  .replace(/<pre><code([^>]*)>([\s\S]*?)\n<\/code><\/pre>/g, (_, attributes, code) =>
    `<div class="snippet"><button hidden aria-live="polite">Copy</button><pre><code${attributes}>${code}</code></pre></div>`)

function versionAssets(html) {
  return html.replace(/(src|href)="([\w.-]+\.(?:css|js))(?:\?v=[\da-f]+)?"/g, (_, attr, file) => {
    const hash = createHash('sha256').update(readFileSync('website/' + file)).digest('hex').slice(0, 8)
    return `${attr}="${file}?v=${hash}"`
  })
}

const index = read('website/index.html')
const page = read('scripts/docs-template.html')
  .replace('<!-- topics -->', () => navigation.join('\n'))
  .replace('<!-- guide -->', () => content)

for (const [, id] of (index + page).matchAll(/href="docs\.html#([^"]+)"/g)) {
  if (!ids.has(id)) throw new Error('Missing documentation target: ' + id)
}
for (const [, id] of page.matchAll(/href="#([^"]+)"/g)) {
  if (!ids.has(id) && !page.includes(`id="${id}"`)) throw new Error('Broken link: #' + id)
}

const examples = readdirSync('docs/examples')
for (const [, name] of page.matchAll(/href="examples\/([^"]+)"/g)) {
  if (!examples.includes(name)) throw new Error('Missing example: ' + name)
}
publish('website/index.html', versionAssets(index))
publish('website/docs.html', versionAssets(page))
if (!check) mkdirSync('website/examples', { recursive: true })
for (const name of examples) {
  publish('website/examples/' + name, read('docs/examples/' + name))
}
