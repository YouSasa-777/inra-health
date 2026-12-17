# -*- coding: utf-8 -*-
"""把 HealthKit 同步代码注入 Capacitor 生成的 iOS 工程。

在 GitHub Actions 的 macOS 机器上，`npx cap add ios` 之后运行：
    python3 tools/patch.py

做的事：
  1. AppDelegate.swift 顶部加 import HealthKit
  2. didFinishLaunching 里插入 InraHealth.start()
  3. 追加 tools/InraHealth.swift 的代码，并把密钥填进去
  4. Info.plist 加健康数据用途说明（不加会被系统直接杀掉）
  5. 生成 App.entitlements（HealthKit 权限）
"""
import os
import plistlib
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
IOS_APP = os.path.join(ROOT, 'ios', 'App', 'App')
DELEGATE = os.path.join(IOS_APP, 'AppDelegate.swift')
PLIST = os.path.join(IOS_APP, 'Info.plist')
ENTITLEMENTS = os.path.join(IOS_APP, 'App.entitlements')
SWIFT_SRC = os.path.join(ROOT, 'tools', 'InraHealth.swift')


def die(msg):
    print('[patch] 失败：' + msg)
    sys.exit(1)


def read(p):
    with open(p, 'r', encoding='utf-8') as f:
        return f.read()


def write(p, s):
    with open(p, 'w', encoding='utf-8') as f:
        f.write(s)


def main():
    if not os.path.exists(DELEGATE):
        die('找不到 AppDelegate.swift，是不是 cap add ios 没成功')

    key = os.environ.get('INRA_KEY', '').strip()
    if not key:
        keyfile = os.path.join(ROOT, 'tools', 'inra-key.txt')
        if os.path.exists(keyfile):
            key = read(keyfile).strip()
    if not key:
        die('环境里没有 INRA_KEY，tools/inra-key.txt 也不存在')

    src = read(DELEGATE)

    # 1. import
    if 'import HealthKit' not in src:
        if 'import Capacitor' in src:
            src = src.replace('import Capacitor', 'import Capacitor\nimport HealthKit', 1)
        else:
            src = 'import HealthKit\n' + src

    # 2. didFinishLaunching 里插入启动调用
    if 'InraHealth.start()' not in src:
        anchor = re.search(
            r'didFinishLaunchingWithOptions[^{]*\{\s*(?:[^\n]*\n)*?\s*return true',
            src)
        if anchor:
            block = anchor.group(0)
            patched = block.replace('return true', 'InraHealth.start()\n        return true', 1)
            src = src.replace(block, patched, 1)
        else:
            # 兜底：在最后一个 } 之前放
            idx = src.rstrip().rfind('}')
            src = src[:idx] + '\n    // patched\n' + src[idx:]
            src = src.replace('class AppDelegate', 'extension AppDelegate { func __inraLaunch() { InraHealth.start() } }\n\nclass AppDelegate', 1)

    # 3. 追加同步实现
    swift = read(SWIFT_SRC).replace('__INRA_KEY__', key)
    if 'final class InraHealth' not in src:
        src = src.rstrip() + '\n\n' + swift + '\n'

    write(DELEGATE, src)
    print('[patch] AppDelegate.swift 已注入，%d 字节' % len(src))

    # 4. Info.plist
    if not os.path.exists(PLIST):
        die('找不到 Info.plist')
    with open(PLIST, 'rb') as f:
        pl = plistlib.load(f)
    pl['NSHealthShareUsageDescription'] = '读取静息心率、HRV、睡眠、步数与活动能量，用于生成你的个人健康看板'
    pl['NSHealthUpdateUsageDescription'] = '本 App 不会写入健康数据'
    pl['UIBackgroundModes'] = list(set(pl.get('UIBackgroundModes', []) + ['fetch']))
    with open(PLIST, 'wb') as f:
        plistlib.dump(pl, f)
    print('[patch] Info.plist 已加健康权限说明')

    # 5. entitlements
    ent = {
        'com.apple.developer.healthkit': True,
        'com.apple.developer.healthkit.access': [],
    }
    with open(ENTITLEMENTS, 'wb') as f:
        plistlib.dump(ent, f)
    print('[patch] App.entitlements 已生成')


if __name__ == '__main__':
    main()
