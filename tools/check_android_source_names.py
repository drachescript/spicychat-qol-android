#!/usr/bin/env python3
"""Reject numbered active source filenames, not release artifacts or archives."""
import argparse
from pathlib import Path
import re


def numbered_sources(root: Path) -> list[str]:
    app = root / 'android_app'
    folders = [app / part for part in ('assets/js', 'assets/native', 'assets/options',
        'assets/css', 'lib', 'test', 'tools', 'android/app/src')]
    folders += [root / 'tools', root / '.github/workflows']
    source_suffixes = {'.js', '.mjs', '.cjs', '.dart', '.kt', '.kts', '.java',
        '.py', '.ps1', '.bat', '.sh', '.css', '.html', '.yaml', '.yml'}
    candidates = {p for folder in folders if folder.is_dir() for p in folder.rglob('*')
                  if p.is_file() and p.suffix.lower() in source_suffixes}
    candidates.update(p for p in root.iterdir() if p.is_file() and p.suffix.lower() in source_suffixes)
    return sorted(p.relative_to(root).as_posix() for p in candidates if re.search(r'\d', p.stem))


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--root', type=Path, required=True)
    args = parser.parse_args()
    problems = numbered_sources(args.root.resolve())
    for name in problems:
        print('ERROR: Use a functional source filename, without version digits: ' + name)
    if problems:
        return 1
    print('PASS: Active Android source basenames contain no digits (file extensions excluded).')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
