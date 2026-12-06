#!/usr/bin/env python3
"""Writes app/dart_defines.json for `flutter build ... --dart-define-from-file=dart_defines.json`.

Values come from environment variables (GitHub repository variables in the release workflows):

  GLUONE_SERVER_URL         required, https://  the Glu-One server (server/api)
  APP_BUNDLE_ID             optional            iOS bundle id, default com.gluone.app
  FIREBASE_PROJECT_ID       optional            push notifications for family alerts; all of the Firebase values
  FIREBASE_SENDER_ID                            come from the Firebase console (Project settings → Your apps).
  FIREBASE_ANDROID_APP_ID                       They are app identifiers, not secrets.
  FIREBASE_ANDROID_API_KEY
  FIREBASE_IOS_APP_ID
  FIREBASE_IOS_API_KEY
"""
import json
import os
import sys
from pathlib import Path

KEYS = ['GLUONE_SERVER_URL', 'APP_BUNDLE_ID', 'FIREBASE_PROJECT_ID', 'FIREBASE_SENDER_ID', 'FIREBASE_ANDROID_APP_ID',
        'FIREBASE_ANDROID_API_KEY', 'FIREBASE_IOS_APP_ID', 'FIREBASE_IOS_API_KEY']

values = {k: os.environ[k].strip() for k in KEYS if os.environ.get(k, '').strip()}
url = values.get('GLUONE_SERVER_URL', '')
if not url.startswith('https://'):
    sys.exit('write_dart_defines: set GLUONE_SERVER_URL to the https:// address of your Glu-One server')
values['GLUONE_SERVER_URL'] = url.rstrip('/')
firebase = [k for k in KEYS if k.startswith('FIREBASE_')]
present = [k for k in firebase if k in values]
if present and len(present) < len(firebase):
    print(f'write_dart_defines: warning, Firebase is partly set (missing {", ".join(k for k in firebase if k not in values)}); '
          'push notifications stay off on the platform that lacks its values', file=sys.stderr)
if not present:
    print('write_dart_defines: no Firebase values; push notifications (family alerts) are off in this build', file=sys.stderr)
out = Path(__file__).resolve().parent.parent / 'dart_defines.json'
out.write_text(json.dumps(values, indent=2) + '\n', encoding='utf-8')
print(f'wrote {out.name}: {", ".join(sorted(values))}')
