#!/usr/bin/env python3
"""Merge additional localization keys (en/ja) into Localizable.xcstrings.
Usage: merge_xcstrings.py <xcstrings path> <additions json path>
"""
import json, sys

def main():
    xc_path, adds_path = sys.argv[1], sys.argv[2]
    with open(xc_path, encoding='utf-8') as f:
        xc = json.load(f)
    with open(adds_path, encoding='utf-8') as f:
        adds = json.load(f)
    strings = xc.setdefault('strings', {})
    for key, langs in adds.items():
        entry = strings.setdefault(key, {})
        locs = entry.setdefault('localizations', {})
        for lang, value in langs.items():
            locs[lang] = {'stringUnit': {'state': 'translated', 'value': value}}
    with open(xc_path, 'w', encoding='utf-8') as f:
        json.dump(xc, f, ensure_ascii=False, indent=2)
    print(f'merged {len(adds)} keys into {xc_path}')

if __name__ == '__main__':
    main()
