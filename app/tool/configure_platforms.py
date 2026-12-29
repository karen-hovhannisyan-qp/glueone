#!/usr/bin/env python3
"""Turns the android/ and ios/ folders made by `flutter create` into the store-ready Glu-One projects.

    cd app
    flutter create --org com.gluone --project-name gluone --platforms android,ios .
    python3 tool/configure_platforms.py            # options: --bundle-id, --android-id

Safe to run again: every change checks whether it is already there. Uses the Python standard library only, so it
runs the same on a developer's Mac and on the GitHub runners. Fails loudly when a file doesn't look like the
Flutter template it expects, instead of guessing.

What it sets
  Android  applicationId, label "Glu-One", minSdk 26, compile/target SDK 36 or newer, release signing from
           android/key.properties, Android Gradle Plugin >= 8.12.1, Kotlin >= 2.2.0, Gradle >= 8.13, backups off
           (the account backs up instead), icons (adaptive + themed), push notification icon and channel.
  iOS      bundle id, display name, permission texts, background modes (Bluetooth + push), languages, the
           entitlements file (push, NFC, time-sensitive alerts), iPhone only, iOS 15.5, Podfile, app icon,
           and the export-compliance answer.
"""
import argparse
import plistlib
import re
import shutil
import sys
from pathlib import Path

APP = Path(__file__).resolve().parent.parent
BRANDING = APP / 'branding'
BRAND_NAVY = '#1B2D6B'
IOS_MIN = '15.5'
MIN_AGP = '8.12.1'
MIN_KOTLIN = '2.2.0'
MIN_GRADLE = '8.13'
MIN_SDK = 26
TARGET_SDK = 36

changes = []


def note(msg):
    changes.append(msg)


def fail(msg):
    sys.exit(f'configure_platforms: {msg}')


def ver(s):
    return tuple(int(x) for x in re.findall(r'\d+', s))


def read(p):
    if not p.exists():
        fail(f'{p.relative_to(APP)} not found. Run flutter create first (see the docstring).')
    return p.read_text(encoding='utf-8')


def write(p, text, what):
    if not p.exists() or p.read_text(encoding='utf-8') != text:
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text, encoding='utf-8')
        note(what)


def sub_once(pattern, repl, text, what, flags=0):
    new, n = re.subn(pattern, repl, text, count=1, flags=flags)
    if n == 0:
        fail(f'expected to find {what}; the Flutter template may have changed')
    return new


# ---------------------------------------------------------------------------------------------------- Android

def android(app_id):
    root = APP / 'android'
    gradle = root / 'app' / 'build.gradle.kts'
    if not gradle.exists():
        if (root / 'app' / 'build.gradle').exists():
            fail('android/app/build.gradle (Groovy) found; this script expects the Kotlin DSL template (Flutter 3.29+). '
                 'Delete android/ and run flutter create again with a current Flutter.')
        read(gradle)
    g = read(gradle)
    g = sub_once(r'applicationId\s*=\s*"[^"]*"', f'applicationId = "{app_id}"', g, 'applicationId')
    if 'maxOf(36, flutter.compileSdkVersion)' not in g:
        g = sub_once(r'compileSdk\s*=\s*[^\n]+', f'compileSdk = maxOf({TARGET_SDK}, flutter.compileSdkVersion)', g, 'compileSdk')
    if 'maxOf(36, flutter.targetSdkVersion)' not in g:
        g = sub_once(r'targetSdk\s*=\s*[^\n]+', f'targetSdk = maxOf({TARGET_SDK}, flutter.targetSdkVersion)', g, 'targetSdk')
    g = sub_once(r'minSdk\s*=\s*[^\n]+', f'minSdk = {MIN_SDK} // Glu-One SDK: BLE + foreground service APIs', g, 'minSdk')
    if 'signingConfigs {' not in g:
        block = '''    // Release signing: android/key.properties (written by the release workflow from GitHub secrets, or by you
    // locally; never commit it or the keystore). Without it, release builds fall back to the debug key.
    signingConfigs {
        create("release") {
            val props = Properties()
            val f = rootProject.file("key.properties")
            if (f.exists()) f.inputStream().use { props.load(it) }
            keyAlias = props.getProperty("keyAlias")
            keyPassword = props.getProperty("keyPassword")
            storeFile = props.getProperty("storeFile")?.let { file(it) }
            storePassword = props.getProperty("storePassword")
        }
    }

    buildTypes {'''
        g = sub_once(r'    buildTypes \{', block, g, 'buildTypes block')
        # Must be an import: inside a Gradle script `java` is the Java plugin extension, so `java.util` doesn't resolve.
        g = 'import java.util.Properties\n\n' + g
        g = sub_once(r'signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)',
                     'signingConfig = if (rootProject.file("key.properties").exists()) signingConfigs.getByName("release") '
                     'else signingConfigs.getByName("debug")', g, 'debug signing line in buildTypes.release')
    # Kotlin 2.2 rejects the old `kotlinOptions {}` block that older templates put inside android {}; move the
    # JVM target to the current `kotlin { compilerOptions {} }` form.
    m = re.search(r'\n    kotlinOptions \{\s*jvmTarget\s*=\s*JavaVersion\.VERSION_(\d+)(?:_\d+)?\.toString\(\)\s*\}\n', g)
    if m:
        g = g[:m.start()] + '\n' + g[m.end():]
        g = g.rstrip('\n') + f'''

kotlin {{
    compilerOptions {{
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_{m.group(1)})
    }}
}}
'''
    elif 'kotlinOptions' in g:
        fail('android/app/build.gradle.kts has a kotlinOptions block this script does not recognise; replace it with '
             'kotlin { compilerOptions { jvmTarget.set(JvmTarget.JVM_17) } }')
    write(gradle, g, 'android/app/build.gradle.kts: id, SDK levels, release signing')

    settings = root / 'settings.gradle.kts'
    s = read(settings)

    def bump(text, plugin, minimum, required=True):
        m = re.search(rf'id\("{re.escape(plugin)}"\) version "([^"]+)"', text)
        if not m:
            if required:
                fail(f'plugin {plugin} not found in settings.gradle.kts')
            return text
        if ver(m.group(1)) < ver(minimum):
            return text[:m.start(1)] + minimum + text[m.end(1):]
        return text

    s = bump(s, 'com.android.application', MIN_AGP)
    # Newer templates may rely on the Android Gradle Plugin's built-in Kotlin and not list this plugin.
    s = bump(s, 'org.jetbrains.kotlin.android', MIN_KOTLIN, required=False)
    write(settings, s, f'android/settings.gradle.kts: AGP >= {MIN_AGP}, Kotlin >= {MIN_KOTLIN}')

    wrapper = root / 'gradle' / 'wrapper' / 'gradle-wrapper.properties'
    w = read(wrapper)
    m = re.search(r'gradle-([\d.]+)-(all|bin)\.zip', w)
    if not m:
        fail('distributionUrl not found in gradle-wrapper.properties')
    if ver(m.group(1)) < ver(MIN_GRADLE):
        w = w[:m.start(1)] + MIN_GRADLE + w[m.end(1):]
    write(wrapper, w, f'gradle-wrapper.properties: Gradle >= {MIN_GRADLE}')

    manifest = root / 'app' / 'src' / 'main' / 'AndroidManifest.xml'
    x = read(manifest)
    x = sub_once(r'android:label="[^"]*"', 'android:label="Glu-One"', x, 'android:label')
    app_tag = re.search(r'<application\b[^>]*>', x)
    if not app_tag:
        fail('<application> not found in AndroidManifest.xml')
    tag = app_tag.group(0)
    extra = ''
    if 'android:roundIcon' not in tag:
        extra += '\n        android:roundIcon="@mipmap/ic_launcher_round"'
    if 'android:allowBackup' not in tag:
        # Readings, sensor keys and the session are restored from the Glu-One account instead; Android backups of
        # Keystore-encrypted data can't be decrypted on another phone anyway.
        extra += '\n        android:allowBackup="false"'
    if 'tools:replace' not in tag:
        # Yuwell's library sets allowBackup="true"; without this the manifest merger stops the build.
        extra += '\n        tools:replace="android:allowBackup"'
    if extra:
        x = x.replace(tag, tag[:-1] + extra + '>', 1)
    if 'xmlns:tools' not in x:
        x = sub_once(r'<manifest ', '<manifest xmlns:tools="http://schemas.android.com/tools" ', x, '<manifest>')
    if 'default_notification_icon' not in x:
        meta = '''        <!-- Family alerts sent through Firebase Cloud Messaging -->
        <meta-data android:name="com.google.firebase.messaging.default_notification_icon" android:resource="@drawable/ic_stat_gluone" />
        <meta-data android:name="com.google.firebase.messaging.default_notification_color" android:resource="@color/gluone_brand" />
        <meta-data android:name="com.google.firebase.messaging.default_notification_channel_id" android:value="cgm_alerts" />
    </application>'''
        x = sub_once(r'    </application>', meta, x, '</application>')
    write(manifest, x, 'AndroidManifest.xml: label, icons, backups off, push defaults')

    res = root / 'app' / 'src' / 'main' / 'res'
    for d in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']:
        for name in ['ic_launcher', 'ic_launcher_round', 'ic_launcher_foreground', 'ic_launcher_monochrome']:
            src = BRANDING / 'android' / f'mipmap-{d}' / f'{name}.png'
            dst = res / f'mipmap-{d}' / f'{name}.png'
            if not dst.exists() or dst.read_bytes() != src.read_bytes():
                dst.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(src, dst)
                note(f'icon {dst.relative_to(APP)}')
    adaptive = '''<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
    <monochrome android:drawable="@mipmap/ic_launcher_monochrome" />
</adaptive-icon>
'''
    write(res / 'mipmap-anydpi-v26' / 'ic_launcher.xml', adaptive, 'adaptive icon')
    write(res / 'mipmap-anydpi-v26' / 'ic_launcher_round.xml', adaptive, 'adaptive round icon')
    write(res / 'values' / 'gluone_colors.xml', f'''<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">{BRAND_NAVY}</color>
    <color name="gluone_brand">{BRAND_NAVY}</color>
</resources>
''', 'colors')
    # Status bar icon for push notifications: the icon's ring and trace, one colour (Android tints it).
    write(res / 'drawable' / 'ic_stat_gluone.xml', '''<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="600"
    android:viewportHeight="600">
    <group android:translateX="-212" android:translateY="-212">
        <path
            android:strokeColor="#FFFFFFFF"
            android:strokeWidth="60"
            android:pathData="M262,512 a250,250 0 1,0 500,0 a250,250 0 1,0 -500,0" />
        <path
            android:strokeColor="#FFFFFFFF"
            android:strokeWidth="50"
            android:strokeLineCap="round"
            android:strokeLineJoin="round"
            android:pathData="M350,575 C400,575 420,440 475,440 S545,560 600,548 S640,505 662,505" />
        <path
            android:fillColor="#FFFFFFFF"
            android:pathData="M630,505 a38,38 0 1,0 76,0 a38,38 0 1,0 -76,0" />
    </group>
</vector>
''', 'notification icon')


# ---------------------------------------------------------------------------------------------------- iOS

INFO = {
    'CFBundleDisplayName': 'Glu-One',
    'CFBundleName': 'Glu-One',
    'NSBluetoothAlwaysUsageDescription': 'Glu-One connects to your glucose sensor over Bluetooth to show your readings and alerts.',
    'NSCameraUsageDescription': 'Glu-One uses the camera to scan the code on your sensor box.',
    'NFCReaderUsageDescription': 'Glu-One reads the sensor code from the applicator.',
    'UIBackgroundModes': ['bluetooth-central', 'remote-notification'],
    'CFBundleLocalizations': ['en', 'ar', 'ckb'],
    'CFBundleDevelopmentRegion': 'en',
    # Only standard HTTPS/TLS and the OS's own cryptography: exempt from export documentation.
    'ITSAppUsesNonExemptEncryption': False,
}

ENTITLEMENTS = '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<!-- Family alerts (push). Xcode switches this to production when exporting for the App Store. -->
	<key>aps-environment</key>
	<string>development</string>
	<!-- Reading the sensor code from the applicator. Only TAG: App Store Connect rejects NDEF here. -->
	<key>com.apple.developer.nfc.readersession.formats</key>
	<array>
		<string>TAG</string>
	</array>
	<!-- Urgent-low alerts break through Focus. -->
	<key>com.apple.developer.usernotifications.time-sensitive</key>
	<true/>
</dict>
</plist>
'''

PODFILE = f'''# Glu-One: iOS {IOS_MIN} (Firebase and the scanner need iOS 15).
platform :ios, '{IOS_MIN}'

# CocoaPods analytics sends network stats synchronously affecting flutter build latency.
ENV['COCOAPODS_DISABLE_STATS'] = 'true'

project 'Runner', {{
  'Debug' => :debug,
  'Profile' => :release,
  'Release' => :release,
}}

def flutter_root
  generated_xcode_build_settings_path = File.expand_path(File.join('..', 'Flutter', 'Generated.xcconfig'), __FILE__)
  unless File.exist?(generated_xcode_build_settings_path)
    raise "#{{generated_xcode_build_settings_path}} must exist. If you're running pod install manually, make sure flutter pub get is executed first"
  end

  File.foreach(generated_xcode_build_settings_path) do |line|
    matches = line.match(/FLUTTER_ROOT\\=(.*)/)
    return matches[1].strip if matches
  end
  raise "FLUTTER_ROOT not found in #{{generated_xcode_build_settings_path}}. Try deleting Generated.xcconfig, then run flutter pub get"
end

require File.expand_path(File.join('packages', 'flutter_tools', 'bin', 'podhelper'), flutter_root)

flutter_ios_podfile_setup

target 'Runner' do
  use_frameworks!

  flutter_install_all_ios_pods File.dirname(File.realpath(__FILE__))
  target 'RunnerTests' do
    inherit! :search_paths
  end
end

post_install do |installer|
  installer.pods_project.targets.each do |target|
    flutter_additional_ios_build_settings(target)
    target.build_configurations.each do |config|
      config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '{IOS_MIN}'
    end
  end
end
'''


def ios(bundle_id):
    root = APP / 'ios'
    info_path = root / 'Runner' / 'Info.plist'
    raw = read(info_path)
    info = plistlib.loads(raw.encode('utf-8'))
    for k, v in INFO.items():
        info[k] = v
    write(info_path, plistlib.dumps(info, sort_keys=False).decode('utf-8'), 'Info.plist: name, permission texts, background modes, languages')

    write(root / 'Runner' / 'Runner.entitlements', ENTITLEMENTS, 'Runner.entitlements: push, NFC, time-sensitive')

    pbx_path = root / 'Runner.xcodeproj' / 'project.pbxproj'
    pbx = read(pbx_path)
    ids = set(re.findall(r'PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);', pbx))
    base = [i for i in ids if not i.endswith('RunnerTests')]
    if not base:
        fail('no PRODUCT_BUNDLE_IDENTIFIER for Runner in project.pbxproj')
    old = min(base, key=len)
    if old != bundle_id:
        pbx = pbx.replace(f'PRODUCT_BUNDLE_IDENTIFIER = {old};', f'PRODUCT_BUNDLE_IDENTIFIER = {bundle_id};')
        pbx = pbx.replace(f'PRODUCT_BUNDLE_IDENTIFIER = {old}.RunnerTests;', f'PRODUCT_BUNDLE_IDENTIFIER = {bundle_id}.RunnerTests;')

    def add_entitlements(m):
        body = m.group(2)
        if f'PRODUCT_BUNDLE_IDENTIFIER = {bundle_id};' in body and 'CODE_SIGN_ENTITLEMENTS' not in body:
            body = '\n\t\t\t\tCODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;' + body
        return m.group(1) + body + m.group(3)

    pbx = re.sub(r'(isa = XCBuildConfiguration;\s*(?:baseConfigurationReference = [^\n]*\n\s*)?buildSettings = \{)(.*?)(\n\t\t\t\};)', add_entitlements, pbx, flags=re.S)
    if pbx.count('CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;') < 3:
        fail('could not add CODE_SIGN_ENTITLEMENTS to the Runner Debug/Release/Profile configurations')

    def raise_target(m):
        return m.group(0) if ver(m.group(1)) >= ver(IOS_MIN) else f'IPHONEOS_DEPLOYMENT_TARGET = {IOS_MIN};'

    pbx = re.sub(r'IPHONEOS_DEPLOYMENT_TARGET = ([\d.]+);', raise_target, pbx)
    # iPhone only: a CGM companion is used on the phone in your pocket, and it avoids iPad review and screenshots.
    pbx = pbx.replace('TARGETED_DEVICE_FAMILY = "1,2";', 'TARGETED_DEVICE_FAMILY = 1;')
    write(pbx_path, pbx, f'project.pbxproj: bundle id {bundle_id}, entitlements, iOS {IOS_MIN}, iPhone only')

    podfile = root / 'Podfile'
    if podfile.exists():
        p = podfile.read_text(encoding='utf-8')
        p2 = re.sub(r"^#?\s*platform :ios, '[\d.]+'", f"platform :ios, '{IOS_MIN}'", p, count=1, flags=re.M)
        write(podfile, p2, f'Podfile: iOS {IOS_MIN}')
    else:
        write(podfile, PODFILE, 'Podfile created')

    icons = root / 'Runner' / 'Assets.xcassets' / 'AppIcon.appiconset'
    if not icons.exists():
        fail('ios/Runner/Assets.xcassets/AppIcon.appiconset not found')
    contents = '''{
  "images" : [
    {
      "filename" : "Icon-1024.png",
      "idiom" : "universal",
      "platform" : "ios",
      "size" : "1024x1024"
    }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
'''
    src = (BRANDING / 'ios' / 'icon-1024.png').read_bytes()
    dst = icons / 'Icon-1024.png'
    if (icons / 'Contents.json').read_text(encoding='utf-8') != contents or not dst.exists() or dst.read_bytes() != src:
        for old_png in icons.glob('*.png'):
            old_png.unlink()
        dst.write_bytes(src)
        (icons / 'Contents.json').write_text(contents, encoding='utf-8')
        note('iOS app icon (single 1024 px, Xcode generates the rest)')


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--bundle-id', default='com.gluone.app', help='iOS bundle identifier (App Store)')
    ap.add_argument('--android-id', default='com.gluone.app', help='Android applicationId (Google Play)')
    args = ap.parse_args()
    for pattern in [r'^[A-Za-z][A-Za-z0-9-]*(\.[A-Za-z0-9-]+)+$']:
        if not re.match(pattern, args.bundle_id):
            fail(f'invalid bundle id {args.bundle_id}')
    if not re.match(r'^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$', args.android_id):
        fail(f'invalid Android application id {args.android_id}')
    if (APP / 'android').exists():
        android(args.android_id)
    if (APP / 'ios').exists():
        ios(args.bundle_id)
    if not (APP / 'android').exists() and not (APP / 'ios').exists():
        fail('no android/ or ios/ folder. Run: flutter create --org com.gluone --project-name gluone --platforms android,ios .')
    print('\n'.join(f'  {c}' for c in changes) if changes else '  already configured, nothing to change')


if __name__ == '__main__':
    main()
