#!/usr/bin/env python3
"""Lists every [PLACEHOLDER] still left in the legal pages and store listings. Run before submitting:

    python3 tools/check_placeholders.py

Exit code 1 while anything is left. Placeholders are text in square brackets, such as [SUPPORT EMAIL],
[YOUR SERVER] or [بريد الدعم], including the "[brackets]" draft notices at the top of the legal pages.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FILES = sorted([*ROOT.glob('server/api/public/legal/*.html'), *ROOT.glob('app/fastlane/metadata/**/*.txt')])
PATTERN = re.compile(r'\[[^\[\]\n]{2,80}\]')

left = 0
for f in FILES:
    for n, line in enumerate(f.read_text(encoding='utf-8').splitlines(), 1):
        for m in PATTERN.finditer(line):
            left += 1
            print(f'{f.relative_to(ROOT)}:{n}: {m.group(0)}')
print(f'\n{left} placeholder(s) left in {len(FILES)} files' if left else f'No placeholders left in {len(FILES)} files.')
sys.exit(1 if left else 0)
