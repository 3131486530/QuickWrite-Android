#!/usr/bin/env bash
#
# QuickWrite 书稿目录 → WebDAV（坚果云）单向同步脚本
#
# 用途：在 Linux 上手动把本地书稿目录镜像备份到 WebDAV，用于应急备份与检查。
# 安全约束：
#   - 默认目标目录为 QuickWrite-CLI，与 App 使用的 QuickWrite 目录隔离，
#     避免脚本缺少 App 基线时与 App 互相判定为对方改动，引发全量重传
#   - 默认 dry-run，只列举远端并打印计划，不写任何数据
#   - 不会删除本地文件；远端删除需显式 --prune --apply
#
# 用法示例：
#   QN_USER=you@example.com QN_PASS=应用密码 ./quickwrite-sync.sh --local ~/QuickWrite
#   QN_USER=you@example.com QN_PASS=应用密码 ./quickwrite-sync.sh --local ~/QuickWrite --apply
#   ./quickwrite-sync.sh --local ~/QuickWrite --download --apply
#
# 依赖：bash、python3（仅标准库）

set -euo pipefail

PROG="$(basename "$0")"

usage() {
  cat <<'USAGE'
用法: quickwrite-sync.sh [选项]

必填:
  --local <目录>         本地书稿根目录（要备份的内容）

远端:
  --url <地址>           WebDAV 地址，默认 https://dav.jianguoyun.com/dav
  --user <账号>          坚果云账号（也可用环境变量 QN_USER）
  --password-file <文件> 存有应用密码的文件（也可用环境变量 QN_PASS）
  --remote-dir <目录>    远端目标目录，默认 QuickWrite-CLI
                         用 QuickWrite 会与 App 共用目录，须加 --force-shared

行为:
  --dry-run              只列举远端并打印计划（默认）
  --apply                实际写入远端
  --download             补齐本地缺失的文件（不会覆盖本地已有内容）
  --prune                删除远端存在但本地已不存在的文件（需配合 --apply）
  --interval <秒>        每次请求之间的间隔，默认 0.8（坚果云按请求计配额）
  --state-dir <目录>     基线文件存放目录，默认 ~/.local/state/quickwrite-sync
  -h, --help             显示本帮助

认证优先级: QN_PASS 环境变量 > --password-file > 交互输入
USAGE
}

QW_URL="${QN_URL:-https://dav.jianguoyun.com/dav}"
QW_USER="${QN_USER:-}"
QW_PASS="${QN_PASS:-}"
QW_PASS_FILE=""
QW_LOCAL=""
QW_REMOTE="QuickWrite-CLI"
QW_STATE="${XDG_STATE_HOME:-$HOME/.local/state}/quickwrite-sync"
QW_INTERVAL="0.8"
QW_DRY=1
QW_DOWNLOAD=0
QW_PRUNE=0
QW_FORCE_SHARED=0

while [ $# -gt 0 ]; do
  case "$1" in
    --local) QW_LOCAL="${2:-}"; shift 2 ;;
    --url) QW_URL="${2:-}"; shift 2 ;;
    --user) QW_USER="${2:-}"; shift 2 ;;
    --password-file) QW_PASS_FILE="${2:-}"; shift 2 ;;
    --remote-dir) QW_REMOTE="${2:-}"; shift 2 ;;
    --state-dir) QW_STATE="${2:-}"; shift 2 ;;
    --interval) QW_INTERVAL="${2:-}"; shift 2 ;;
    --dry-run) QW_DRY=1; shift ;;
    --apply) QW_DRY=0; shift ;;
    --download) QW_DOWNLOAD=1; shift ;;
    --prune) QW_PRUNE=1; shift ;;
    --force-shared) QW_FORCE_SHARED=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage; exit 2 ;;
  esac
done

if [ -z "$QW_LOCAL" ]; then
  echo "缺少 --local 参数" >&2
  usage
  exit 2
fi

if [ ! -d "$QW_LOCAL" ]; then
  echo "本地目录不存在: $QW_LOCAL" >&2
  exit 1
fi

QW_REMOTE="${QW_REMOTE#/}"
QW_REMOTE="${QW_REMOTE%/}"
if [ -z "$QW_REMOTE" ]; then
  echo "远端目录不能为空" >&2
  exit 2
fi

# 与 App 共用目录时缺少基线，双方会把对方的上传当成新改动，反复全量重传
if [ "$QW_REMOTE" = "QuickWrite" ] && [ "$QW_FORCE_SHARED" -ne 1 ]; then
  echo "拒绝执行: 远端目录 QuickWrite 正被 App 使用。" >&2
  echo "脚本无法读取 App 的同步基线，共用目录会导致双方互相判定为改动、反复重传。" >&2
  echo "如确需共用，请加 --force-shared，并先停用 App 的云同步。" >&2
  exit 3
fi

if [ -z "$QW_USER" ]; then
  printf 'WebDAV 账号: '
  read -r QW_USER
fi

if [ -z "$QW_PASS" ]; then
  if [ -n "$QW_PASS_FILE" ]; then
    if [ ! -f "$QW_PASS_FILE" ]; then
      echo "密码文件不存在: $QW_PASS_FILE" >&2
      exit 1
    fi
    QW_PASS="$(head -n 1 "$QW_PASS_FILE")"
  else
    if [ ! -t 0 ]; then
      echo "未提供密码: 请设置 QN_PASS 或使用 --password-file" >&2
      exit 1
    fi
    printf 'WebDAV 应用密码: '
    read -rs QW_PASS
    printf '\n'
  fi
fi

command -v python3 >/dev/null 2>&1 || {
  echo "需要 python3（仅用标准库）" >&2
  exit 1
}

mkdir -p "$QW_STATE"

export QW_URL QW_USER QW_PASS QW_LOCAL QW_REMOTE QW_STATE QW_INTERVAL
export QW_DRY QW_DOWNLOAD QW_PRUNE

exec python3 - <<'PY'
import base64
import hashlib
import http.client
import os
import sys
import time
import urllib.parse
import xml.etree.ElementTree as ET

DAV = '{DAV:}'

URL = os.environ['QW_URL'].rstrip('/')
USER = os.environ['QW_USER']
PASS = os.environ['QW_PASS']
LOCAL = os.path.abspath(os.path.expanduser(os.environ['QW_LOCAL']))
REMOTE = os.environ['QW_REMOTE'].strip('/')
STATE = os.path.expanduser(os.environ['QW_STATE'])
INTERVAL = float(os.environ['QW_INTERVAL'])
DRY = os.environ['QW_DRY'] == '1'
DOWNLOAD = os.environ['QW_DOWNLOAD'] == '1'
PRUNE = os.environ['QW_PRUNE'] == '1'

MANIFEST = os.path.join(STATE, 'manifest.tsv')
SKIP_SUFFIX = ('.qwsync-tmp', '.tmp', '.swp')
SKIP_NAMES = {'.DS_Store', 'Thumbs.db', 'desktop.ini'}

parsed = urllib.parse.urlsplit(URL)
SCHEME = parsed.scheme
HOST = parsed.hostname
PORT = parsed.port
BASE_PATH = parsed.path.rstrip('/')

AUTH = 'Basic ' + base64.b64encode((USER + ':' + PASS).encode()).decode()

stats = {'requests': 0, 'upload': 0, 'download': 0, 'skip': 0, 'remove': 0, 'bytes': 0}


def quote_path(path):
    return urllib.parse.quote(path, safe='/')


def abs_path(rel):
    """远端目录内的相对路径转绝对 URL 路径"""
    rel = rel.strip('/')
    root = BASE_PATH + '/' + quote_path(REMOTE)
    return root if not rel else root + '/' + quote_path(rel)


def throttle():
    if INTERVAL > 0:
        time.sleep(INTERVAL)


def send(method, url_path, body=None, headers=None, length=None):
    """发一次请求，返回 (status, headers, body_bytes)"""
    throttle()
    stats['requests'] += 1
    cls = http.client.HTTPSConnection if SCHEME == 'https' else http.client.HTTPConnection
    conn = cls(HOST, PORT, timeout=60)
    try:
        hdrs = {'Authorization': AUTH, 'User-Agent': 'quickwrite-sync'}
        if headers:
            hdrs.update(headers)
        if length is not None:
            hdrs['Content-Length'] = str(length)
        conn.request(method, url_path, body=body, headers=hdrs)
        resp = conn.getresponse()
        data = resp.read()
        return resp.status, dict(resp.getheaders()), data
    finally:
        conn.close()


def propfind(url_path, depth):
    status, _, data = send('PROPFIND', url_path, headers={'Depth': str(depth)})
    if status == 404:
        return []
    if status not in (207, 200):
        raise RuntimeError('PROPFIND %s 失败: HTTP %d' % (url_path, status))
    return parse_multistatus(data)


def parse_multistatus(data):
    entries = []
    root = ET.fromstring(data)
    for resp in root.findall(DAV + 'response'):
        href = resp.findtext(DAV + 'href') or ''
        prop = None
        for propstat in resp.findall(DAV + 'propstat'):
            status_line = propstat.findtext(DAV + 'status') or ''
            if ' 200' in status_line:
                prop = propstat.find(DAV + 'prop')
                break
        if prop is None:
            continue
        is_dir = prop.find(DAV + 'resourcetype/' + DAV + 'collection') is not None
        size_text = prop.findtext(DAV + 'getcontentlength')
        entries.append({
            'href': urllib.parse.unquote(href),
            'is_dir': is_dir,
            'size': int(size_text) if size_text and size_text.isdigit() else 0,
            'etag': (prop.findtext(DAV + 'getetag') or '').strip('"'),
        })
    return entries


def remote_rel(href):
    """把服务端返回的 href 折算成远端目录内的相对路径"""
    path = urllib.parse.urlsplit(href).path if '://' in href else href
    root = BASE_PATH + '/' + quote_path(REMOTE)
    if path.rstrip('/') == root:
        return ''
    if not path.startswith(root + '/'):
        return None
    return urllib.parse.unquote(path[len(root) + 1:]).strip('/')


def list_remote():
    """逐层列举远端：坚果云不接受 Depth: infinity，逐层更稳"""
    tree = {}
    pending = ['']
    seen = set()
    while pending:
        rel = pending.pop()
        if rel in seen:
            continue
        seen.add(rel)
        for entry in propfind(abs_path(rel), 1):
            child = remote_rel(entry['href'])
            if child is None or child == '':
                continue
            if entry['is_dir']:
                pending.append(child)
                continue
            name = os.path.basename(child)
            if name in SKIP_NAMES or name.endswith(SKIP_SUFFIX):
                continue
            tree[child] = {'size': entry['size'], 'etag': entry['etag']}
    return tree


CREATED_DIRS = set()


def ensure_remote_dir(rel_dir):
    """逐级创建远端目录，包含目标根目录本身"""
    full = REMOTE if not rel_dir else REMOTE + '/' + rel_dir.strip('/')
    parts = full.split('/')
    for i in range(1, len(parts) + 1):
        sub = '/'.join(parts[:i])
        if sub in CREATED_DIRS:
            continue
        status, _, _ = send('MKCOL', BASE_PATH + '/' + quote_path(sub))
        if status not in (201, 204, 405, 301, 302):
            raise RuntimeError('MKCOL %s 失败: HTTP %d' % (sub, status))
        CREATED_DIRS.add(sub)


def put_file(rel, local_path, size):
    ensure_remote_dir(os.path.dirname(rel))
    with open(local_path, 'rb') as fh:
        body = fh.read()
    status, _, _ = send('PUT', abs_path(rel), body=body, length=len(body))
    if status not in (200, 201, 204):
        raise RuntimeError('PUT %s 失败: HTTP %d' % (rel, status))


def get_file(rel, local_path):
    status, _, data = send('GET', abs_path(rel))
    if status != 200:
        raise RuntimeError('GET %s 失败: HTTP %d' % (rel, status))
    tmp = local_path + '.qwsync-tmp'
    os.makedirs(os.path.dirname(local_path), exist_ok=True)
    with open(tmp, 'wb') as fh:
        fh.write(data)
        fh.flush()
        os.fsync(fh.fileno())
    os.replace(tmp, local_path)


def delete_remote(rel):
    status, _, _ = send('DELETE', abs_path(rel))
    if status not in (200, 202, 204, 404):
        raise RuntimeError('DELETE %s 失败: HTTP %d' % (rel, status))


def sha1_of(path):
    h = hashlib.sha1()
    with open(path, 'rb') as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b''):
            h.update(chunk)
    return h.hexdigest()


def scan_local():
    files = {}
    for root, dirs, names in os.walk(LOCAL):
        dirs[:] = sorted(d for d in dirs if not d.startswith('.'))
        for name in sorted(names):
            if name in SKIP_NAMES or name.endswith(SKIP_SUFFIX) or name.startswith('.'):
                continue
            full = os.path.join(root, name)
            rel = os.path.relpath(full, LOCAL).replace(os.sep, '/')
            files[rel] = full
    return files


def load_manifest():
    data = {}
    if not os.path.exists(MANIFEST):
        return data
    with open(MANIFEST, encoding='utf-8') as fh:
        for line in fh:
            line = line.rstrip('\n')
            if not line:
                continue
            parts = line.split('\t')
            if len(parts) == 3:
                data[parts[0]] = {'size': int(parts[1]), 'sha1': parts[2]}
    return data


def save_manifest(data):
    tmp = MANIFEST + '.tmp'
    with open(tmp, 'w', encoding='utf-8') as fh:
        for rel in sorted(data):
            item = data[rel]
            fh.write('%s\t%d\t%s\n' % (rel, item['size'], item['sha1']))
        fh.flush()
        os.fsync(fh.fileno())
    os.replace(tmp, MANIFEST)


def human(n):
    for unit in ('B', 'KB', 'MB', 'GB'):
        if n < 1024 or unit == 'GB':
            return ('%.1f %s' % (n, unit)) if unit != 'B' else ('%d B' % n)
        n /= 1024.0


def main():
    print('远端   : %s/%s' % (URL, REMOTE))
    print('本地   : %s' % LOCAL)
    print('模式   : %s' % ('dry-run（不写入）' if DRY else 'apply'))
    print('基线   : %s' % MANIFEST)
    print()

    local = scan_local()
    manifest = load_manifest()
    print('本地文件 %d 个' % len(local))

    remote = list_remote()
    print('远端文件 %d 个（已发请求 %d 次）' % (len(remote), stats['requests']))
    print()

    uploads = []
    for rel, path in local.items():
        size = os.path.getsize(path)
        known = manifest.get(rel)
        remote_item = remote.get(rel)
        if remote_item is not None and remote_item['size'] == size and known is not None:
            digest = known['sha1'] if known['size'] == size else None
            if digest is None:
                digest = sha1_of(path)
            if manifest.get(rel, {}).get('sha1') == digest:
                stats['skip'] += 1
                continue
        uploads.append(rel)

    downloads = []
    if DOWNLOAD:
        for rel in remote:
            if rel not in local:
                downloads.append(rel)

    removes = []
    if PRUNE:
        for rel in remote:
            if rel not in local:
                removes.append(rel)

    for rel in uploads:
        size = os.path.getsize(local[rel])
        print('[上传] %s (%s)' % (rel, human(size)))
        if not DRY:
            put_file(rel, local[rel], size)
            manifest[rel] = {'size': size, 'sha1': sha1_of(local[rel])}
            save_manifest(manifest)
            stats['upload'] += 1
            stats['bytes'] += size

    for rel in downloads:
        info = remote[rel]
        print('[下载] %s (%s)' % (rel, human(info['size'])))
        if not DRY:
            target = os.path.join(LOCAL, rel)
            get_file(rel, target)
            manifest[rel] = {'size': info['size'], 'sha1': sha1_of(target)}
            save_manifest(manifest)
            stats['download'] += 1
            stats['bytes'] += info['size']

    for rel in removes:
        print('[删除远端] %s' % rel)
        if not DRY:
            delete_remote(rel)
            manifest.pop(rel, None)
            save_manifest(manifest)
            stats['remove'] += 1

    print()
    print('跳过 %d，上传 %d，下载 %d，删除 %d，请求 %d 次，传输 %s'
          % (stats['skip'], stats['upload'], stats['download'], stats['remove'],
             stats['requests'], human(stats['bytes'])))
    if DRY and (uploads or downloads or removes):
        print('以上为 dry-run 结果，加 --apply 才会真正写入')


try:
    main()
except Exception as exc:  # noqa: BLE001
    print('失败: %s' % exc, file=sys.stderr)
    sys.exit(1)
PY