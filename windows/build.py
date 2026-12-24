"""Build the Windows x64 desktop client and its per-user installer.
Run from any directory. The builder requires aethc, LLVM/LLD, Python and a
.NET SDK. It does not need Windows, Visual Studio, an API key or signing keys.
"""
import argparse
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[1]
WIN = ROOT / 'windows'
BUILD = ROOT / 'build' / 'windows'
DIST = ROOT / 'dist'
VERSION = '1.5.0'
STEM = 'Aether-Chat-' + VERSION + '-Windows-x64'
PACKAGES = {
    'microsoft.netframework.referenceassemblies.net48': ('1.0.3', '8a7e348538e7eb91351696911689f49e3d4f63f8bab517432bbe159b8b1104a2'),
    'microsoft.web.webview2': ('1.0.4402.50', 'ce932a5fc2e49a050839434eec3d31f8ff0b7cb8e2ffcc79cb541b256f4b1f2b'),
    'newtonsoft.json': ('13.0.4', 'f09081d457405baf35a973fa0c50d6bf272ed683f2568c5a620a49da952f6529'),
}
REFS = 'mscorlib System System.Core System.Net.Http System.Windows.Forms System.Drawing System.IO.Compression System.IO.Compression.FileSystem System.Xml System.Xml.Linq System.Runtime.Serialization Microsoft.CSharp'.split()
UI = 'agent.js agent.css chat.css chat.js format.js index.html mark-night.svg sky.js tools.css tools.js'.split()

def exe(name):
    for path in [os.getenv('LLVM_BIN'), '/opt/homebrew/opt/llvm/bin',
                 '/opt/homebrew/opt/lld/bin', '/usr/local/opt/llvm/bin', '/usr/local/opt/lld/bin']:
        if path and shutil.which(name, path=path):
            return shutil.which(name, path=path)
    return shutil.which(name) or name

def run(*argv):
    subprocess.run([str(x) for x in argv], cwd=ROOT, check=True)

def get_package(cache, name):
    version, digest = PACKAGES[name]
    file = f'{name}.{version}.nupkg'
    target = cache / file
    if not target.exists():
        with urllib.request.urlopen(f'https://api.nuget.org/v3-flatcontainer/{name}/{version}/{file}', timeout=120) as src:
            data = src.read()
        if hashlib.sha256(data).hexdigest() != digest:
            raise ValueError('Unexpected download hash for ' + file)
        target.write_bytes(data)
    if hashlib.sha256(target.read_bytes()).hexdigest() != digest:
        raise ValueError('Unexpected cached file hash for ' + file)
    return zipfile.ZipFile(target)

def libraries(cache, refs, app):
    refs.mkdir()
    licenses = app / 'Licenses'
    licenses.mkdir()
    with get_package(cache, 'microsoft.netframework.referenceassemblies.net48') as pack:
        for name in REFS:
            file = name + '.dll'
            (refs / file).write_bytes(pack.read('build/.NETFramework/v4.8/' + file))
    with get_package(cache, 'microsoft.web.webview2') as pack:
        for assembly in ['Core', 'WinForms']:
            file = 'Microsoft.Web.WebView2.' + assembly + '.dll'
            (app / file).write_bytes(pack.read('lib/net462/' + file))
        (app / 'WebView2Loader.dll').write_bytes(pack.read('runtimes/win-x64/native/WebView2Loader.dll'))
        for file in ['LICENSE.txt', 'NOTICE.txt']:
            (licenses / ('WebView2-' + file)).write_bytes(pack.read(file))
    with get_package(cache, 'newtonsoft.json') as pack:
        (app / 'Newtonsoft.Json.dll').write_bytes(pack.read('lib/net45/Newtonsoft.Json.dll'))
        (licenses / 'Newtonsoft.Json-LICENSE.md').write_bytes(pack.read('LICENSE.md'))
    shutil.copyfile(ROOT / 'licenses/AetherLang-Apache-2.0.txt', licenses / 'AetherLang-Apache-2.0.txt')
    shutil.copyfile(ROOT / 'LICENSE', app / 'LICENSE.txt')
    shutil.copyfile(ROOT / 'skills/cocoa-way/SKILL.md', app / 'cocoa-way.md')
    (app / 'ui').mkdir()
    for name in UI:
        shutil.copyfile(ROOT / 'ui' / name, app / 'ui' / name)

def native(stage, app):
    run('aethc', 'build', 'src/main.aeth', '-O', '2', '--target', 'x86_64-pc-windows-gnu',
        '--emit-obj', '-o', stage / 'chat.obj')
    run(exe('clang'), '-target', 'x86_64-pc-windows-msvc', '-O2', '-ffreestanding', '-c',
        'windows/bridge.c', '-o', stage / 'bridge.obj')
    imports = 'malloc calloc free realloc memcpy memmove strlen cos sin'
    (stage / 'ucrt.def').write_text('LIBRARY ucrtbase.dll\nEXPORTS\n'+imports.replace(' ', '\n')+'\n', encoding='ascii')
    run(exe('llvm-dlltool'), '-d', stage / 'ucrt.def', '-m', 'i386:x86-64', '-l', stage / 'ucrt.lib')
    exports = 'boot action restore refresh quit end poll chunk limits local_progress sky wave price pause'
    run(exe('lld-link'), '/dll', '/noentry', '/nodefaultlib', '/machine:x64', '/dynamicbase', '/nxcompat',
        '/opt:ref', '/Brepro', '/out:' + str(app / 'AetherCore.dll'), '/implib:' + str(stage / 'core.lib'),
        stage / 'chat.obj', stage / 'bridge.obj', stage / 'ucrt.lib', *['/export:ac_' + s for s in exports.split()])

def build(cache, test):
    cache.mkdir(exist_ok=True, parents=True)
    BUILD.mkdir(exist_ok=True, parents=True)
    DIST.mkdir(exist_ok=True)
    sdks = subprocess.check_output(['dotnet', '--list-sdks'], text=True)
    ver, home = re.findall(r'^(\S+) \[(.+)\]', sdks, re.M)[-1]
    csc = Path(home) / ver / 'Roslyn/bincore/csc.dll'
    with tempfile.TemporaryDirectory(dir=BUILD) as tmp:
        stage = Path(tmp)
        app, refs = stage / 'AetherChat', stage / 'refs'
        app.mkdir()
        libraries(cache, refs, app)
        native(stage, app)
        common = ['dotnet', csc, '/noconfig', '/nostdlib+', '/nologo', '/optimize+', '/debug-',
                  '/deterministic+', '/platform:x64', '/langversion:latest', '/utf8output', '/codepage:65001',
                  '/win32manifest:windows/app.manifest', '/win32icon:windows/App.ico',
                  '/pathmap:' + str(ROOT) + '=.', *['/reference:' + str(p) for p in sorted(refs.glob('*.dll'))]]
        desktop = [*['/reference:' + str(p) for p in sorted(app.glob('*.dll')) if p.name.startswith(('Microsoft.', 'Newtonsoft.'))],
                   *['windows/' + n + '.cs' for n in ('Core', 'Window', 'Credentials', 'Transport', 'Resources', 'Results', 'LocalShell')]]
        run(*common, '/target:winexe', '/out:' + str(app / 'AetherChat.exe'), *desktop)
        for fname in ('AetherChat.exe', 'Uninstall.exe'):
            (app / (fname + '.config')).write_text(
                '<configuration><startup><supportedRuntime version="v4.0" sku=".NETFramework,Version=v4.8"/>'
                '</startup></configuration>\n', encoding='utf-8')
        run(*common, '/target:winexe', '/define:REMOVE', '/out:' + str(app / 'Uninstall.exe'), 'windows/Setup.cs')
        archive = DIST / (STEM + '.zip')
        with zipfile.ZipFile(archive, 'w', compression=zipfile.ZIP_DEFLATED) as z:
            for file in sorted(p for p in app.rglob('*') if p.is_file()):
                item = zipfile.ZipInfo(file.relative_to(app).as_posix(), (2026, 12, 24, 0, 0, 0))
                item.create_system = 0
                item.external_attr = 32
                z.writestr(item, file.read_bytes(), zipfile.ZIP_DEFLATED, compresslevel=9)
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        (stage / 'Hash.cs').write_text('static class Payload { public const string Hash = "'+digest+'"; }\n', encoding='ascii')
        setup = DIST / (STEM + '-Setup.exe')
        run(*common, '/target:winexe', '/out:' + str(setup), '/resource:' + str(archive) + ',Payload.zip',
            'windows/Setup.cs', stage / 'Hash.cs')
        if test:
            run(*common, '/target:exe', '/define:AC_TEST', '/out:' + str(BUILD / 'OfflineTests.exe'),
                *desktop, 'windows/OfflineTests.cs')
        for f in (archive, setup):
            print(hashlib.sha256(f.read_bytes()).hexdigest(), f.name)

if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--cache', type=Path, default=BUILD / 'nuget')
    parser.add_argument('--test', action='store_true', help='also compile the offline Windows test host')
    args = parser.parse_args()
    build(args.cache.resolve(), args.test)
