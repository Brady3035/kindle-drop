# Talks to the Kindle over USB (MTP) using calibre's own device code.
# Run by calibre-debug. The Kindle leaves USB mode when a session closes and only
# returns after replugging, so this holds ONE session open until stdin closes.
# Reads one JSON command per line: {"cmd": "list"} or {"cmd": "send", "path": ..., "name": ...}
import json, os, signal, sys

BOOK_EXTS = ('.azw3', '.azw', '.kfx', '.mobi', '.prc', '.pdf', '.azw8')
SPARE = 20 * 1024 * 1024


def reply(**kw):
    # calibre prints its own chatter, so the app looks for this marker
    print('\n@@' + json.dumps(kw), flush=True)


class Problem(Exception):
    pass


class DiskKindle:
    """Older Kindles, which mount as an ordinary USB drive."""

    def __init__(self, root):
        self.root, self.docs = root, os.path.join(root, 'documents')

    def books(self):
        for base, dirs, files in os.walk(self.docs):
            dirs[:] = [x for x in dirs if x.lower() != 'dictionaries' and not x.lower().endswith('.sdr')]
            yield from (f for f in files if f.lower().endswith(BOOK_EXTS) and not f.startswith('.'))

    def send(self, path, name):
        import shutil
        dest = os.path.join(self.docs, name)
        if os.path.exists(dest):
            raise Problem('A book with this name is already on the Kindle')
        if os.path.getsize(path) + SPARE > shutil.disk_usage(self.root).free:
            raise Problem('Not enough space on the Kindle')
        try:
            self.write(dest, open(path, 'rb').read())
        except OSError as e:
            print(e, file=sys.stderr)
            raise Problem('The copy failed. Check the cable, then try again')
        try:
            from calibre.devices.kindle.driver import thumbnail_filename
            with open(path, 'rb') as f:
                thumb, name = thumbnail(f, 500), thumbnail_filename(f)
            folder = os.path.join(self.root, 'system', 'thumbnails')
            if thumb and name and os.path.isdir(folder):
                self.write(os.path.join(folder, name), thumb[2])
        except Exception as e:
            print('cover:', e, file=sys.stderr)

    def write(self, dest, data):
        # Write under a temporary name, so a pulled cable never leaves a broken book.
        part = dest + '.part'
        try:
            with open(part, 'wb') as f:
                f.write(data)
                f.flush()
                os.fsync(f.fileno())
            os.replace(part, dest)
        except OSError:
            if os.path.exists(part):
                os.remove(part)
            raise

    def shutdown(self):
        pass


def thumbnail(f, height):
    from calibre.ebooks.metadata.meta import get_metadata
    from calibre.utils.img import scale_image
    f.seek(0)
    mi = get_metadata(f, 'azw3')
    f.seek(0)
    return scale_image(mi.cover_data[1], height, height) if mi.cover_data and mi.cover_data[1] else None


def disk_kindle():
    for v in sorted(os.listdir('/Volumes')):
        root = os.path.join('/Volumes', v)
        if v.lower().startswith('kindle') and os.path.isdir(os.path.join(root, 'documents')):
            try:
                os.listdir(os.path.join(root, 'documents'))
            except PermissionError:
                raise Problem('Allow Kindle Drop to use removable volumes in System Settings > Privacy & Security > Files and Folders')
            return DiskKindle(root)


def connect():
    disk = disk_kindle()
    if disk is not None:
        return disk
    from calibre.devices.mtp.driver import MTP_DEVICE
    from calibre.devices.scanner import DeviceScanner
    d = MTP_DEVICE(None)
    d.startup()
    s = DeviceScanner()
    s.scan()
    cd = d.detect_managed_devices(s.devices, force_refresh=True)
    if cd is None:
        raise Problem('Kindle not found. Plug it in and unlock it')
    try:
        d.open(cd, 'kindle-drop')
    except Exception:
        raise Problem("Can't open the Kindle. Unlock it, unplug it and plug it back in. If calibre is open, quit it")
    if not d.is_kindle:
        d.shutdown()
        raise Problem("The connected device isn't a Kindle")
    return d


def documents(d):
    for storage in d.filesystem_cache.entries:
        docs = storage.folder_named('documents')
        if docs is not None:
            return storage, docs
    raise Problem('Unlock the Kindle to see its books')


def walk(folder):
    for f in folder.files:
        if f.name.lower().endswith(BOOK_EXTS):
            yield f.name
    for sub in folder.folders:
        if sub.name.lower() != 'dictionaries' and not sub.name.lower().endswith('.sdr'):
            yield from walk(sub)


def books(d):
    found = d.books() if isinstance(d, DiskKindle) else walk(documents(d)[1])
    return sorted(set(found), key=str.lower)


def send(d, path, name):
    if isinstance(d, DiskKindle):
        return d.send(path, name)
    from calibre.ebooks.metadata.meta import get_metadata
    storage, docs = documents(d)
    if docs.file_named(name) is not None:
        raise Problem('A book with this name is already on the Kindle')
    size = os.path.getsize(path)
    if size + SPARE > d.free_space()[0]:
        raise Problem('Not enough space on the Kindle')
    with open(path, 'rb') as f:
        mi = get_metadata(f, 'azw3')
        f.seek(0)
        try:
            sent = d.put_file(docs, name, f, size, replace=False)
        except Exception as e:
            print(e, file=sys.stderr)
            raise Problem('The copy failed. Check the cable and free space, then try again')
        if sent.size != size:
            d.delete_file_or_folder(sent)
            raise Problem('Copy was incomplete. Try again')
        # The cover is a nicety: never fail a delivered book over it.
        try:
            mi.thumbnail = thumbnail(f, d.THUMBNAIL_HEIGHT)
            if mi.thumbnail:
                d.upload_cover(docs, docs.mtp_relpath + (name.lower(),), storage, mi, f)
        except Exception as e:
            print('cover:', e, file=sys.stderr)


def handle(d, c):
    try:
        # If USB hangs, die rather than freeze the app's queue.
        signal.alarm(900 if c['cmd'] == 'send' else 60)
        if c['cmd'] == 'send':
            send(d, c['path'], c['name'])
        reply(ok=True, books=books(d))
    except Problem as e:
        reply(ok=False, error=str(e))
    finally:
        signal.alarm(0)


def main():
    signal.signal(signal.SIGALRM, signal.SIG_DFL)
    signal.alarm(60)
    try:
        d = connect()
    except Problem as e:
        reply(ok=False, error=str(e))
        return
    signal.alarm(0)
    try:
        reply(ok=True)
        for line in iter(sys.stdin.readline, ''):
            handle(d, json.loads(line))
    finally:
        signal.alarm(20)
        d.shutdown()


main()
