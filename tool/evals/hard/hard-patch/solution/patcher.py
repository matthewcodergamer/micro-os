import re

HEADER = re.compile(r"@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")


class PatchError(ValueError):
    def __init__(self, hunk, reason="does not fit"):
        super().__init__(f"hunk {hunk} {reason}")
        self.hunk = hunk


def split_lines(text):
    """The lines of [text], each with its newline if it has one."""
    lines = text.split("\n")
    last = lines.pop()
    return [line + "\n" for line in lines] + ([last] if last else [])


def parse(patch):
    lines = patch.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    hunks = []
    i = 0
    while i < len(lines):
        header = HEADER.match(lines[i])
        i += 1
        if not header:
            continue
        number = len(hunks) + 1
        start, count, _, new_count = header.groups()
        need_old = 1 if count is None else int(count)
        need_new = 1 if new_count is None else int(new_count)
        old, new = [], []
        hunk = (int(start), need_old, old, new)
        while need_old or need_new:
            if i >= len(lines):
                raise PatchError(number, "is shorter than its header says")
            line = lines[i]
            i += 1
            if line.startswith("\\"):
                no_newline(kind, old, new, number)
                continue
            kind = line[:1] if line not in ("", "\r") else " "
            body = (line[1:] if line[:1] == " " or kind != " " else line) + "\n"
            if kind not in " +-":
                raise PatchError(number, "has a line that is neither context nor a change")
            if kind != "+":
                old.append(body)
                need_old -= 1
            if kind != "-":
                new.append(body)
                need_new -= 1
            if need_old < 0 or need_new < 0:
                raise PatchError(number, "is longer than its header says")
        if i < len(lines) and lines[i].startswith("\\") and (old or new):
            no_newline(kind, old, new, number)
            i += 1
        hunks.append(hunk)
    return hunks


def no_newline(kind, old, new, number):
    for side in ([old] if kind == "-" else [new] if kind == "+" else [old, new]):
        if side and side[-1].endswith("\n"):
            side[-1] = side[-1][:-1]


def apply_patch(text, patch):
    lines = split_lines(text)
    result = []
    done = 0  # lines of the old file that are taken care of
    moved = 0  # how far hunks were found from where they said
    for number, (start, count, old, new) in enumerate(parse(patch), 1):
        wanted = (start if count == 0 else start - 1) + moved
        if not old:
            if not done <= wanted <= len(lines):
                raise PatchError(number)
            place = wanted
        else:
            places = [p for p in range(done, len(lines) - len(old) + 1) if lines[p : p + len(old)] == old]
            if not places:
                raise PatchError(number)
            place = min(places, key=lambda p: (abs(p - wanted), p))
            moved += place - wanted
        result += lines[done:place] + new
        done = place + len(old)
    result += lines[done:]
    return "".join(result)
