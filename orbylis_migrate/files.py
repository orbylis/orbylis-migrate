# orbylis-keep-file
"""Moving and rewriting files, the same way for the system and for a home folder."""
import errno
import os
import shutil
import subprocess

from . import names

LIMIT = 4 * 1024 * 1024


def read_text(path):
    """The text of a small regular file, or None for anything else."""
    if os.path.islink(path) or not os.path.isfile(path) or os.path.getsize(path) > LIMIT:
        return None
    with open(path, "rb") as handle:
        raw = handle.read()
    if b"\0" in raw:
        return None
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError:
        return None


def write_text(path, text):
    """Replaces the file in one step, keeping its owner and mode."""
    stat = os.stat(path)
    temporary = path + ".orbylis-new"
    with open(temporary, "w", encoding="utf-8", newline="") as handle:
        handle.write(text)
    os.chmod(temporary, stat.st_mode)
    if os.geteuid() == 0:
        os.chown(temporary, stat.st_uid, stat.st_gid)
    os.replace(temporary, path)


def rewrite(path, change):
    text = read_text(path)
    if text is not None:
        new = change(text)
        if new != text:
            write_text(path, new)
            return True
    return False


def rename(old, new):
    """os.rename, falling back to a copy for a folder the kernel will not rename (one still in a lower layer)."""
    try:
        os.rename(old, new)
    except OSError as error:
        if error.errno != errno.EXDEV:
            raise
        # cp keeps owners, links and security labels, which shutil would lose
        if subprocess.run(["cp", "-a", "--", old, new]).returncode != 0:
            raise
        if os.path.isdir(old) and not os.path.islink(old):
            shutil.rmtree(old)
        else:
            os.unlink(old)


def move(old, new, link, log):
    """Renames old to new, leaving a link behind so a rolled-back system still finds it. Returns whether it moved."""
    if os.path.islink(old) or not os.path.exists(old) or old == new:
        return False
    if os.path.lexists(new):
        if os.path.isdir(new) and not os.path.islink(new) and not os.listdir(new):
            os.rmdir(new)
        else:
            log("both exist, left alone: %s and %s" % (old, new))
            return False
    try:
        rename(old, new)
    except OSError as error:
        log("could not move %s: %s" % (old, error))
        return False
    if link:
        os.symlink(os.path.basename(new), old)
    return True


def rename_children(folder, link, log):
    """Renames each entry of folder that carries an old name. Returns the new paths."""
    moved = []
    if os.path.isdir(folder):
        for name in sorted(os.listdir(folder)):
            new = names.filename(name)
            if new != name and move(os.path.join(folder, name), os.path.join(folder, new), link, log):
                moved.append(os.path.join(folder, new))
    return moved


def walk_files(folder):
    for directory, _, files in os.walk(folder):
        for name in files:
            yield os.path.join(directory, name)
