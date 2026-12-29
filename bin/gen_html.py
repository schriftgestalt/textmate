#!/usr/bin/env python3
"""Generates an HTML page from a TextMate Markdown document, as gen_html does.

gen_html needs Ruby and multimarkdown. This script needs only Python 3, so the
Xcode project can build the About window's pages on any machine. It knows the
Markdown that TextMate's documents use: headings, paragraphs, nested lists,
indented code, HTML blocks, inline and reference links, code spans and
emphasis. A metadata header (Title, CSS, JS, Meta) at the top fills the header
template. HTML blocks with ERB code are left out: they need gen_html's Ruby
(the GitHub credits of the Contributions page).
"""
import argparse
import html
import re
import sys

BLOCK_TAGS = ('address article aside blockquote div dl fieldset figure footer form h1 h2 h3 h4 h5 h6 '
              'header hr noscript ol p pre script section style table ul').split()
LIST_MARKER = re.compile(r'^( {0,3})([*+-]|\d+\.)[ \t]+')


def wrap_key_equivalents(text):
  def wrap(match):
    if match.group(1):
      return f"<kbd class='tabTrigger'>{match.group(1)}</kbd>"
    if match.group(2):
      return f"(<kbd class='keyEquivalent'>{match.group(2)}</kbd>)"
    return f"<kbd class='keyEquivalent'>{match.group(0)}</kbd>"
  return re.sub(r' `([^`]+⇥)` | \( ([⌃⌥⇧⌘↓↑←→]+) \) | ( [⎋⇥↩⌅⌫⌦] | [⌃⌥⇧⌘]+ ( (?=[ ]|-\w+) | F\d+ | . ) ) ',
                wrap, text, flags=re.X)


def wrap_authors(text):
  return re.sub(r'\*\[(.+?)\]\*', r"<span class='credit'>\1</span>", text)


def wrap_in_article(text):
  return re.sub(r'<h2\b.*>.*</h2>(?s:.*?)(?=\s*<h2|\Z)', lambda m: f'<article>\n{m.group(0)}\n</article>\n', text)


def dedent(line):
  """Removes one level (a tab or up to four spaces) of indentation."""
  if line.startswith('\t'):
    return line[1:]
  return re.sub(r'^ {1,4}', '', line)


def indented(line):
  return line.startswith('\t') or line.startswith('    ')


class Converter:
  def __init__(self, references):
    self.references = references
    self.saved, self.depth = [], 0

  # Inline markup

  def inline(self, text):
    """Converts inline markup; a link's label is converted by a nested call,
    which leaves the placeholders of protected text to the outermost call."""
    saved = self.saved
    self.depth += 1
    try:
      return self.inline_markup(text, saved)
    finally:
      self.depth -= 1

  def inline_markup(self, text, saved):
    def keep(value):
      saved.append(value)
      return f'\x00{len(saved) - 1}\x00'

    text = re.sub(r'(`+)(.+?)\1', lambda m: keep(f'<code>{html.escape(m.group(2).strip(), quote=False)}</code>'), text)
    text = re.sub(r'\\([\\`*_{}\[\]()#+\-.!<>])', lambda m: keep(html.escape(m.group(1), quote=False)), text)
    text = re.sub(r'(?is)<script\b.*?</script>', lambda m: keep(m.group(0)), text)
    text = re.sub(r'<((?:https?|mailto):[^>\s]+)>', lambda m: keep(self.link(m.group(1), html.escape(m.group(1)))), text)
    text = re.sub(r'</?[A-Za-z][A-Za-z0-9]*(?:\s+[^<>]*)?/?>|<!--.*?-->', lambda m: keep(m.group(0)), text)

    def inline_link(match):
      url, title = match.group(2), match.group(3)
      return keep(self.link(url, self.inline(match.group(1)), title))

    def reference_link(match):
      key = (match.group(2) or match.group(1)).lower()
      if key not in self.references:
        return match.group(0)
      url, title = self.references[key]
      return keep(self.link(url, self.inline(match.group(1)), title))

    text = re.sub(r'\[([^\]]+)\]\(\s*<?([^)\s>]*)>?(?:\s+"([^"]*)")?\s*\)', inline_link, text)
    text = re.sub(r'\[([^\]]+)\](?: ?\[([^\]]*)\])?', reference_link, text)
    text = text.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')
    text = re.sub(r'&amp;(#?\w+;)', r'&\1', text)
    text = re.sub(r'(\*\*|__)(?=\S)(.+?)(?<=\S)\1', r'<strong>\2</strong>', text)
    text = re.sub(r'(?<![\w*])\*(?=[^\s*])(.+?)(?<=[^\s*])\*(?![\w*])', r'<em>\1</em>', text)
    text = re.sub(r'(?<![\w_])_(?=[^\s_])(.+?)(?<=[^\s_])_(?![\w_])', r'<em>\1</em>', text)
    text = re.sub(r' {2,}\n', '<br />\n', text)
    while self.depth == 1 and '\x00' in text:
      text = re.sub(r'\x00(\d+)\x00', lambda m: saved[int(m.group(1))], text)
    return text

  def link(self, url, label, title=None):
    title = f' title="{html.escape(title)}"' if title else ''
    return f'<a href="{html.escape(url)}"{title}>{label}</a>'

  # Blocks

  def blocks(self, lines):
    out, index = [], 0
    while index < len(lines):
      line = lines[index]
      if not line.strip():
        index += 1
        continue
      tag = re.match(r'^<([A-Za-z][A-Za-z0-9]*)\b', line)
      if tag and tag.group(1).lower() in BLOCK_TAGS:
        index = self.html_block(lines, index, tag.group(1), out)
      elif re.match(r'^#{1,6}[ \t]', line):
        level = len(line) - len(line.lstrip('#'))
        content = line[level:].strip().rstrip('#').strip()
        out.append(f'<h{level}>{self.inline(content)}</h{level}>')
        index += 1
      elif indented(line):
        index = self.code_block(lines, index, out)
      elif LIST_MARKER.match(line):
        index = self.list_block(lines, index, out)
      else:
        index = self.paragraph(lines, index, out)
    return '\n\n'.join(out)

  def html_block(self, lines, index, tag, out):
    end = index
    closing = re.compile(rf'</{tag}>', re.I)
    if not closing.search(lines[index]) and not re.search(r'/>\s*$', lines[index]):
      while end + 1 < len(lines) and not closing.match(lines[end + 1]):
        end += 1
      end = min(end + 1, len(lines) - 1)
    block = '\n'.join(lines[index:end + 1])
    if '<%' not in block:
      out.append(block)
    return end + 1

  def code_block(self, lines, index, out):
    code = []
    while index < len(lines) and (indented(lines[index]) or not lines[index].strip()):
      code.append(dedent(lines[index]))
      index += 1
    while code and not code[-1].strip():
      code.pop()
    out.append('<pre><code>' + html.escape('\n'.join(code), quote=False) + '\n</code></pre>')
    return index

  def paragraph(self, lines, index, out):
    text = []
    while index < len(lines) and lines[index].strip():
      line = lines[index]
      if text and (re.match(r'^#{1,6}[ \t]', line) or LIST_MARKER.match(line)):
        break
      text.append(line.strip() if not line.endswith('  ') else line.lstrip())
      index += 1
    out.append('<p>' + self.inline('\n'.join(text)) + '</p>')
    return index

  def list_block(self, lines, index, out):
    ordered = LIST_MARKER.match(lines[index]).group(2)[0].isdigit()
    items, loose = [], False
    while index < len(lines):
      marker = LIST_MARKER.match(lines[index])
      if not marker or marker.group(2)[0].isdigit() != ordered:
        break
      item = [lines[index][marker.end():]]
      index += 1
      while index < len(lines):
        line = lines[index]
        if not line.strip():
          following = next((l for l in lines[index + 1:] if l.strip()), None)
          if following is not None and indented(following):
            item.append('')
            index += 1
            continue
          if following is not None and LIST_MARKER.match(following) \
             and LIST_MARKER.match(following).group(2)[0].isdigit() == ordered:
            loose = True
          index += 1
          break
        if indented(line):
          item.append(dedent(line))
        elif LIST_MARKER.match(line) or re.match(r'^(#{1,6}[ \t]|<)', line):
          break
        else:
          item.append(line)
        index += 1
      if '' in item:
        loose = True
      items.append(item)
      if index < len(lines) and not LIST_MARKER.match(lines[index]):
        break
    tag = 'ol' if ordered else 'ul'
    body = []
    for item in items:
      content = self.blocks(item)
      if not loose:
        content = re.sub(r'^<p>(.*?)</p>', r'\1', content, count=1, flags=re.S)
      body.append(f'<li>{content}</li>')
    out.append(f'<{tag}>\n' + '\n'.join(body) + f'\n</{tag}>')
    return index


def expand_template(path, values):
  """Expands the header template: <%= name %> and each loops over the metadata."""
  text = open(path, encoding='utf-8').read()

  def loop(match):
    name, variables, body = match.group(1), match.group(2).split(','), match.group(3)
    result = []
    entries = values[name].items() if isinstance(values[name], dict) else [(v,) for v in values[name]]
    for entry in entries:
      local = dict(zip((v.strip() for v in variables), entry))
      result.append(re.sub(r'<%=\s*(\w+)\s*%>', lambda m: html.escape(local[m.group(1)]), body))
    return ''.join(result)

  text = re.sub(r'[ \t]*<%-\s*(\w+)\.each do \|([^|]+)\|\s*-%>\n(.*?)[ \t]*<%-\s*end\s*-%>\n', loop, text, flags=re.S)
  return re.sub(r'<%=\s*(\w+)\s*%>', lambda m: html.escape(str(values[m.group(1)])), text)


def main():
  parser = argparse.ArgumentParser(description='generates HTML file from markdown and optional template(s)', add_help=False)
  parser.add_argument('-?', '--help', action='help')
  parser.add_argument('-h', '--header')
  parser.add_argument('-f', '--footer')
  parser.add_argument('-t', '--title', default='untitled')
  parser.add_argument('file', nargs='?')
  arguments = parser.parse_args()

  document = open(arguments.file, encoding='utf-8').read() if arguments.file else sys.stdin.read()
  document = wrap_authors(wrap_key_equivalents(document))
  head = re.match(r'\A((?:\w+:[ \t]+.*\n)*)\n?', document)
  headers = {key.lower(): value.strip() for key, value in re.findall(r'^(\w+):[ \t]+(.*)$', head.group(1), re.M)}
  body = document[head.end():]

  values = dict(page_title=headers.get('title', arguments.title),
                css_files=[f for f in re.split(r',\s*', headers.get('css', '')) if f],
                js_files=[f for f in re.split(r',\s*', headers.get('js', '')) if f],
                meta_data=dict(re.findall(r'(.*?)="(.*?)"(?:,\s*)?', headers.get('meta', ''))))

  references = {}

  def reference(match):
    references[match.group(1).lower()] = (match.group(2), match.group(3))
    return ''
  body = re.sub(r'^ {0,3}\[([^\]]+)\]:[ \t]*<?(\S+?)>?(?:[ \t]+["(](.*)[")])?[ \t]*$', reference, body, flags=re.M)

  output = sys.stdout
  if arguments.header:
    output.write(expand_template(arguments.header, values))
  output.write(wrap_in_article(Converter(references).blocks(body.split('\n'))) + '\n')
  if arguments.footer:
    output.write(expand_template(arguments.footer, values))


if __name__ == '__main__':
  main()
