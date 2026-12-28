#!/usr/bin/env python3
"""Parse local TTML with namespace-aware XML, preserving timed syllables/spaces."""
import json
import re
import sys
import xml.etree.ElementTree as ET

def local(name):
    return name.rsplit('}', 1)[-1]

def time_value(raw, default=None):
    if raw is None: return default
    raw = raw.strip()
    m = re.fullmatch(r'(\d+(?:\.\d+)?)(ms|h|m|s)', raw)
    if m: return float(m[1]) * {'ms': .001, 's': 1, 'm': 60, 'h': 3600}[m[2]]
    parts = raw.split(':')
    try:
        if len(parts) in (2, 3):
            total = 0
            for part in parts: total = total * 60 + float(part)
            return total
    except ValueError: pass
    raise ValueError('Unsupported TTML time: ' + raw)

def parse_ttml(content):
    if len(content) > 4 * 1024 * 1024: raise ValueError('TTML too large')
    if '<!DOCTYPE' in content.upper() or '<!ENTITY' in content.upper():
        raise ValueError('TTML entities are not supported')
    try: root = ET.fromstring(content)
    except ET.ParseError as exc: raise ValueError(str(exc)) from exc
    # Apple/AMLL lyric documents intentionally use absolute media times on
    # nested spans. Generic TTML follows parent-relative time containers.
    absolute = bool(re.search(r'xmlns(?::[\w-]+)?=["\'][^"\']*(?:music\.apple\.com|/ns/amll)', content))
    intervals, spaces = {}, {}
    xml_space = '{http://www.w3.org/XML/1998/namespace}space'

    def resolve(node, base=0, parent_end=None, preserve=False):
        preserve = node.get(xml_space, 'preserve' if preserve else 'default') == 'preserve'
        spaces[node] = preserve
        begin = time_value(node.get('begin'), 0)
        start = begin if absolute and node.get('begin') is not None else base + begin
        end = time_value(node.get('end'), None)
        if end is not None: end = end if absolute else base + end
        elif node.get('dur') is not None: end = start + time_value(node.get('dur'))
        if parent_end is not None: end = min(end, parent_end) if end is not None else parent_end
        cursor = start
        child_ends = []
        for child in node:
            child_start, child_end = resolve(child, cursor if node.get('timeContainer') == 'seq' else start, end, preserve)
            if child_end is not None:
                child_ends.append(child_end)
                cursor = child_end
        if end is None:
            end = max(child_ends) if child_ends else (start + 6 if local(node.tag) in ('p', 'span') else None)
        intervals[node] = (start, end)
        return start, end

    resolve(root)
    lines = []
    for p in root.iter():
        if local(p.tag) != 'p': continue
        start, end = intervals[p]
        if end is None: end = start + 6
        agent = next((v for k, v in p.attrib.items() if local(k) == 'agent'), '')
        groups = {False: {'text': '', 'words': [], 'prefix': ''}, True: {'text': '', 'words': [], 'prefix': ''}}

        def append(text, bg, timing, preserve):
            if not text: return
            if not preserve: text = re.sub(r'[\t\r\n ]+', ' ', text)
            group = groups[bg]
            group['text'] += text
            if timing:
                group['words'].append({'text': group['prefix'] + text, 'time': timing[0], 'endTime': timing[1]})
                group['prefix'] = ''
            elif group['words']:
                group['words'][-1]['text'] += text
            else: group['prefix'] += text

        def walk(node, bg=False, timing=None):
            role = next((v for k, v in node.attrib.items() if local(k) == 'role'), '')
            bg = bg or role in ('x-bg', 'background')
            if node is not p and node.get('begin') is not None:
                timing = intervals[node]
            preserve = spaces[node]
            append(node.text, bg, timing, preserve)
            for child in node:
                if local(child.tag) == 'br': append('\n', bg, timing, True)
                else: walk(child, bg, timing)
                append(child.tail, bg, timing, preserve)

        walk(p)
        for bg, group in groups.items():
            if not group['text'].strip(): continue
            words = group['words']
            text = group['text'] if spaces[p] else group['text'].strip()
            if words and not spaces[p]:
                words[0]['text'] = words[0]['text'].lstrip()
                words[-1]['text'] = words[-1]['text'].rstrip()
            lines.append({'time': min(w['time'] for w in words) if bg and words else start,
                          'endTime': max(w['endTime'] for w in words) if bg and words else end,
                          'text': text, 'words': words,
                          'background': bg, 'agent': agent})
    return sorted(lines, key=lambda x: x['time'])

if __name__ == '__main__':
    try:
        with open(sys.argv[1], encoding='utf-8-sig') as stream: content = stream.read(4*1024*1024+1)
        print(json.dumps(parse_ttml(content), ensure_ascii=False))
    except (ValueError, OSError, IndexError) as exc:
        print(json.dumps({'error': str(exc)}))
        sys.exit(1)
