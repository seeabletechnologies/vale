#!/usr/bin/env python3
"""Build Vale's local streaming library from upstream sources. Requires Xcode."""
import concurrent.futures as cf
from pathlib import Path
import hashlib, os, subprocess as sp, sys

root = Path(__file__).resolve().parent
work = Path(os.environ.get('VALE_ENGINE_WORK', root / '.build')).resolve()
work.mkdir(parents=True, exist_ok=True)
os.chdir(work)

def dependency(url, sha, file, paths=()):
    if not Path(file).exists():
        sp.run(['curl','-fLsS','--retry','2',url,'-o',file],check=True)
    if hashlib.sha256(Path(file).read_bytes()).hexdigest() != sha:
        sys.exit('Incorrect SHA-256 for '+file)
    if not Path(paths[0] if paths else 'libtorrent-rasterbar-2.0.16').exists():
        sp.run(['tar','-xf', file, *paths],check=True)

dependency('https://github.com/arvidn/libtorrent/releases/download/v2.0.16/libtorrent-rasterbar-2.0.16.tar.gz',
           '8463b8d786141c3923dbf54ab34e5c3312af9913b591239cb0e30f66ead34b9b','lt.tar.gz')
dependency('https://archives.boost.io/release/1.88.0/source/boost_1_88_0.tar.bz2',
           '46d9d2c06637b219270877c9e16155cbd015b6dc84349af064c088e9b5b12f7b','boost.tar.bz2',
           ['boost_1_88_0/boost','boost_1_88_0/LICENSE_1_0.txt'])
lt = work / 'libtorrent-rasterbar-2.0.16'
src = sorted((lt/'src').rglob('*.cpp')) + sorted((lt/'deps/try_signal').glob('*.cpp'))
targets = {'appletvsimulator':'arm64-apple-tvos26.0-simulator', 'appletvos':'arm64-apple-tvos26.0','macosx':'arm64-apple-macosx14.0'}
platforms = sys.argv[1:] or ['appletvsimulator','appletvos']
compiler = sp.check_output(['xcrun','-f','clang++'],text=True).strip()
for platform in platforms:
    output = work / ('obj-'+platform)
    output.mkdir(exist_ok=True)
    sdk = sp.check_output(['xcrun','--sdk',platform,'--show-sdk-path'],text=True).strip()
    flags = [compiler, '-isysroot',sdk,'-target',targets[platform],'-std=c++17','-O1','-g0','-fvisibility=hidden',
             '-ffile-prefix-map='+str(work)+'=Sources','-ffile-prefix-map='+str(root)+'=TVEngine',
             '-fvisibility-inlines-hidden','-Wno-deprecated-declarations','-Wno-deprecated-builtins',
             '-DNDEBUG','-DTORRENT_NO_DEPRECATE','-DTORRENT_DISABLE_LOGGING','-DTORRENT_USE_I2P=0',
             '-DTORRENT_USE_COMMONCRYPTO=1','-DTORRENT_HAVE_MMAP=0','-DBOOST_ASIO_ENABLE_CANCELIO',
             '-DBOOST_ASIO_NO_DEPRECATED','-DTORRENT_BUILDING_LIBRARY','-DBOOST_EXCEPTION_DISABLE',
             '-DBOOST_ASIO_HAS_STD_CHRONO','-D_FILE_OFFSET_BITS=64','-Iboost_1_88_0',
             '-I'+str(lt/'include'),'-I'+str(lt/'deps/try_signal'),'-I'+str(root/'include')]
    header = output/'prefix.hpp'
    pch = output/'prefix.pch'
    if not pch.exists() or Path(__file__).stat().st_mtime > pch.stat().st_mtime:
        header.write_text('#include "libtorrent/config.hpp"\n#include "libtorrent/socket.hpp"\n#include "libtorrent/torrent_handle.hpp"\n#include "libtorrent/torrent_info.hpp"\n')
        sp.run(flags+['-x','c++-header',str(header),'-o',str(pch)],check=True)
    def build(f):
        dst = output/(f.parent.name+'_'+f.stem+'.o')
        if not dst.exists() or max(pch.stat().st_mtime, f.stat().st_mtime, (root/'include/ValeTorrent.h').stat().st_mtime if f.parent == root else 0) > dst.stat().st_mtime:
            result = sp.run(flags+['-include-pch',str(pch),'-c',str(f),'-o',str(dst)],capture_output=True,text=True)
            if result.returncode:
                print(f.name,result.stderr[:2200],flush=True)
                return None
        return str(dst)
    print('Building', platform,flush=True)
    files = src + [root/'ValeTorrent.cpp']
    with cf.ThreadPoolExecutor(max_workers=6) as pool:
        objects = list(pool.map(build,files))
    if None in objects: sys.exit('Compilation failed')
    out = (work if platform == 'macosx' else root)/platform
    out.mkdir(exist_ok=True)
    sp.run(['xcrun','libtool','-static','-no_warning_for_no_symbols','-o',str(out/'libValeTorrent.a'),*objects],check=True)
    print('Built',out/'libValeTorrent.a',flush=True)
