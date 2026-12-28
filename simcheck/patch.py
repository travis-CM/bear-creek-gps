# Side branch only: puts the debug hooks into the checked-out tree on the runner (never committed to ios/).
import re, shutil
def sub(f, a, b):
    s = open(f).read(); assert s.count(a) == 1, (f, a, s.count(a)); open(f, 'w').write(s.replace(a, b))
W = 'ios/Watch/BearCreekWatchApp.swift'
sub(W, '.onAppear { m.start() }', '.onAppear { m.start(); SimHook.run(m) }\n        .transformEnvironment(\\.isLuminanceReduced) { if SimHook.dim { $0 = true } }')
sub(W, '.onChange(of: m.resetTick) { _, _ in', '.defaultScrollAnchor(SimHook.scroll ? .bottom : .top)\n                .onChange(of: m.resetTick) { _, _ in\n                    if SimHook.scroll { return }')
shutil.copy('simcheck/SimHook.swift', 'ios/Watch/SimHook.swift')
A = 'ios/iOS/BearCreekGPSApp.swift'
sub(A, 'WebContainer(bridge: bridge)', 'SimPhone.root(bridge)')
sub(A, 'bridge.start()', 'bridge.start(); SimPhone.run(bridge)')
shutil.copy('simcheck/SimPhone.swift', 'ios/iOS/SimPhone.swift')
s = open('ios/Live/LiveWidget.swift').read()
s, n = re.subn(r'@main\nstruct LiveBundle.*?\n}\n', '', s, flags=re.S); assert n == 1
open('ios/iOS/LivePreview.swift', 'w').write(s + open('simcheck/preview_tail.swift').read())
import os; os.makedirs('ios/SimUITests', exist_ok=True); shutil.copy('simcheck/SimUITests.swift', 'ios/SimUITests/')
open('ios/project.yml', 'a').write('''
  SimUITests:
    type: bundle.ui-testing
    platform: iOS
    sources: [SimUITests]
    dependencies: [{target: BearCreekGPS}]
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.travisgafford.bearcreekgps.simuitests
        GENERATE_INFOPLIST_FILE: YES
        TEST_TARGET_NAME: BearCreekGPS
schemes:
  SimUI:
    build: {targets: {BearCreekGPS: all, SimUITests: [test]}}
    test: {targets: [SimUITests]}
''')
