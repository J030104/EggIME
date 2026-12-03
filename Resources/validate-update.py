import posixpath, stat, sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as archive:
    names = set()
    total = 0
    for item in archive.infolist():
        name = item.filename
        assert name and not name.startswith('/') and '\\' not in name and all(p not in ('.', '..') for p in name.split('/')), 'unsafe archive path'
        assert name not in names, 'duplicate path'
        names.add(name)
        total += item.file_size
        assert total < 4_000_000_000, 'archive too large'
        # Only the application is needed; scripts from the archive are never run.
        assert name.startswith('EggIME.app/') or name in ('EggIME.app', 'install.command', 'README.md', 'SHA256SUMS.txt'), 'unexpected layout'
        mode = item.external_attr >> 16
        if stat.S_ISLNK(mode):
            target = archive.read(item).decode('utf-8')
            resolved = posixpath.normpath(posixpath.join(posixpath.dirname(name), target))
            assert not target.startswith('/') and resolved.startswith('EggIME.app/'), 'escaping symlink'
    assert 'EggIME.app/Contents/Info.plist' in names
    # A path may not be nested beneath an archive symlink.
    links = {i.filename.rstrip('/') for i in archive.infolist() if stat.S_ISLNK(i.external_attr >> 16)}
    assert not any(any('/'.join(n.split('/')[:j]) in links for j in range(1,len(n.split('/')))) for n in names), 'symlink ancestor'

    targets = {i.filename.rstrip('/'): archive.read(i).decode('utf-8') for i in archive.infolist() if stat.S_ISLNK(i.external_attr >> 16)}
    for name, target in targets.items():
        current = name.split('/')[:-1]
        pending = target.split('/')
        hops = 0
        while pending:
            part = pending.pop(0)
            if part in ('', '.'):
                continue
            if part == '..':
                assert len(current) > 1, 'symlink chain escapes app'
                current.pop()
                continue
            current.append(part)
            key = '/'.join(current)
            if key in targets:
                hops += 1
                assert hops < 40, 'cyclic symlink'
                current.pop()
                pending = targets[key].split('/') + pending
        assert current and current[0] == 'EggIME.app', 'symlink chain escapes app'
