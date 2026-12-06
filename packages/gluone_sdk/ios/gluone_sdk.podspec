Pod::Spec.new do |s|
  s.name             = 'gluone_sdk'
  s.version          = '1.0.0'
  s.summary          = 'Glu-One SDK: CGM Bluetooth engine for Flutter (Yuwell AT5 vendor layer).'
  s.description      = 'CoreBluetooth link, sensor session and the Yuwell libCGMAlgo vendor bridge, with reconnection fixes.'
  s.homepage         = 'https://example.com/gluone'
  s.license          = { :type => 'Proprietary', :text => 'Glu-One SDK. Contains the Yuwell CGM SDK, which may only be redistributed with Yuwell\'s permission.' }
  s.author           = { 'Glu-One' => 'dev@example.com' }
  s.source           = { :path => '.' }
  s.platform         = :ios, '15.5'
  s.swift_version    = '5.9'
  s.dependency 'Flutter'

  s.source_files        = 'Classes/**/*.{swift,h,m}'
  # Only the shim is public; the raw SDK headers stay private (their class names — Glucose, Verify, Trend… —
  # would otherwise leak into Swift).
  s.public_header_files = 'Classes/Vendor/Yuwell/YuwellBridge.h'
  s.preserve_paths      = 'Frameworks/libCGMAlgo.a', 'Classes/Vendor/Yuwell/SDK/*.h'
  # Privacy manifest (required-reason APIs and collected data), bundled with the pod.
  s.resource_bundles    = { 'gluone_sdk_privacy' => ['Resources/PrivacyInfo.xcprivacy'] }
  s.frameworks          = 'CoreBluetooth', 'CoreNFC', 'UserNotifications', 'Security'

  # libCGMAlgo.a is arm64 *device only*. Link it only for iphoneos; on the simulator YuwellBridge.m compiles to
  # stubs (TARGET_OS_SIMULATOR) so the app builds and runs in demo mode.
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'OTHER_LDFLAGS[sdk=iphoneos*]' => '$(inherited) -force_load "$(PODS_TARGET_SRCROOT)/Frameworks/libCGMAlgo.a"',
    'HEADER_SEARCH_PATHS' => '$(inherited) "$(PODS_TARGET_SRCROOT)/Classes/Vendor/Yuwell/SDK"',
  }
end
