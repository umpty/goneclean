"""Prints everything below the given paths, one line each: what it is, its rights, times, attributes and content."""
import hashlib
import os
import stat
import subprocess
import sys


def describe(path):
    facts = os.lstat(path)
    kind = stat.S_IFMT(facts.st_mode)
    if kind == stat.S_IFLNK:
        content = "link " + os.readlink(path)
    elif kind == stat.S_IFREG:
        try:
            with open(path, "rb") as file:
                content = hashlib.sha256(file.read()).hexdigest()
        except OSError as problem:
            content = "closed %d" % problem.errno
    else:
        content = "-"
    names = subprocess.run(["/usr/bin/xattr", "-s", "-l", "-x", path], capture_output=True).stdout
    rights = subprocess.run(["/bin/ls", "-lde", path], capture_output=True, text=True).stdout.split("\n", 1)[1]
    # The time of a folder changes when something in it goes and comes back. That of what was moved does not.
    return [oct(facts.st_mode), facts.st_uid, facts.st_gid, facts.st_ino, facts.st_flags, facts.st_mtime_ns,
            hashlib.sha256(names).hexdigest()[:16], " ".join(rights.split()), content]


for start in sys.argv[1:]:
    if not os.path.lexists(start):
        continue
    found = [start]
    if os.path.isdir(start) and not os.path.islink(start):
        for folder, folders, files in os.walk(start):
            found += [os.path.join(folder, name) for name in folders + files]
    for path in sorted(found):
        print(repr(path), *describe(path))
