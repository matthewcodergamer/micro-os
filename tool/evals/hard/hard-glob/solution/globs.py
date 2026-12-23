from functools import lru_cache

# A pattern becomes a graph: alternatives share what follows them, so nested
# braces never multiply. Tokens: ("lit", c), ("any",), ("star",), ("set", neg,
# items), ("alt", [sequences]).


def _parse(p, i=0, inside=False):
    """The tokens from [i]; inside braces, stops at a , or } of its level."""
    seq = []
    while i < len(p):
        c = p[i]
        if inside and c in ",}":
            return seq, i
        if c == "\\" and i + 1 < len(p):
            seq.append(("lit", p[i + 1]))
            i += 2
        elif c == "*":
            j = i
            while j < len(p) and p[j] == "*":
                j += 1
            seq.append(("star", j - i))
            i = j
        elif c == "?":
            seq.append(("any",))
            i += 1
        elif c == "[":
            found = _set(p, i)
            seq.append(found[0] if found else ("lit", "["))
            i = found[1] if found else i + 1
        elif c == "{":
            found = _braces(p, i)
            seq.append(found[0] if found else ("lit", "{"))
            i = found[1] if found else i + 1
        else:
            seq.append(("lit", c))
            i += 1
    return (None, i) if inside else (seq, i)


def _set(p, i):
    j = i + 1
    neg = j < len(p) and p[j] in "!^"
    j += neg
    chars, first = [], True
    while j < len(p) and (p[j] != "]" or first):
        first = False
        if p[j] == "\\" and j + 1 < len(p):
            chars.append((p[j + 1], True))
            j += 2
        else:
            chars.append((p[j], False))
            j += 1
    if j >= len(p):
        return None
    items, k = [], 0
    while k < len(chars):
        if k + 2 < len(chars) and chars[k + 1] == ("-", False):
            items.append((chars[k][0], chars[k + 2][0]))
            k += 3
        else:
            items.append((chars[k][0], chars[k][0]))
            k += 1
    return ("set", neg, tuple(items)), j + 1


def _braces(p, i):
    options, j = [], i + 1
    while True:
        seq, j = _parse(p, j, True)
        if seq is None:
            return None
        options.append(seq)
        if p[j] == "}":
            return (("alt", options), j + 1) if len(options) > 1 else None
        j += 1


def matches(pattern, path):
    """Whether the whole [path] matches the glob [pattern]."""
    nodes = [("end",)]

    def build(seq, after):
        for token in reversed(seq):
            if token[0] == "alt":
                nodes.append(("fork", [build(option, after) for option in token[1]]))
            else:
                nodes.append((*token, after))
            after = len(nodes) - 1
        return after

    start = build(_parse(pattern)[0], 0)
    n = len(path)

    def close(states):
        """Follows forks; a state is (node, at the start of a pattern segment)."""
        todo, seen = list(states), set()
        while todo:
            state = todo.pop()
            if state in seen:
                continue
            seen.add(state)
            node = nodes[state[0]]
            if node[0] == "fork":
                todo += [(k, state[1]) for k in node[1]]
        return seen

    @lru_cache(None)
    def ends(k):
        """Whether the pattern can end its segment right at node [k]."""
        node = nodes[k]
        if node[0] == "end":
            return True
        if node[0] == "fork":
            return any(ends(x) for x in node[1])
        return node[0] == "lit" and node[1] == "/"

    @lru_cache(None)
    def slashes(k):
        """The nodes after a / at [k], through forks."""
        node = nodes[k]
        if node[0] == "fork":
            return frozenset(x for f in node[1] for x in slashes(f))
        return frozenset([node[2]]) if node[0] == "lit" and node[1] == "/" else frozenset()

    @lru_cache(None)
    def finish(k):
        node = nodes[k]
        return node[0] == "end" or (node[0] == "fork" and any(finish(x) for x in node[1]))

    # states: (node, position kind) with kind "s" start of segment, "m" middle,
    # "g" inside a ** that is a whole segment (at the start of a path segment),
    # "G" inside a segment that ** is swallowing
    def expand(states, i):
        fresh = i == 0 or path[i - 1] == "/"
        todo, seen = list(states), set()
        while todo:
            s = todo.pop()
            if s in seen:
                continue
            seen.add(s)
            k, kind = s
            node = nodes[k]
            if node[0] == "fork":
                todo += [(x, kind) for x in node[1]]
            elif node[0] == "star" and kind in "sm":
                whole = kind == "s" and node[1] == 2 and ends(node[2])
                if whole:
                    todo.append((k, "g"))
                    todo += [(x, "s") for x in slashes(node[2])] if fresh else []
                else:
                    todo.append((node[2], "m" if not (fresh and i < n and path[i] == ".") else "x"))
        return seen

    states = expand({(start, "s")}, 0)
    for i, c in enumerate(path):
        fresh = i == 0 or path[i - 1] == "/"
        hidden = fresh and c == "."
        following = set()
        for k, kind in states:
            node = nodes[k]
            name = node[0]
            if name == "star" and kind in "gG":
                if kind == "g" and hidden:
                    continue
                if c == "/":
                    if kind == "G":
                        following.add((k, "g"))
                        following |= {(x, "s") for x in slashes(node[2])}
                else:
                    following.add((k, "G"))
                continue
            if kind == "x":
                continue
            if name == "lit" and node[1] == c:
                following.add((node[2], "s" if c == "/" else "m"))
            elif c == "/" or hidden:
                continue
            elif name == "any":
                following.add((node[1], "m"))
            elif name == "set":
                if any(a <= c <= b for a, b in node[2]) != node[1]:
                    following.add((node[3], "m"))
            elif name == "star" and kind in "sm":
                following.add((k, "m"))
        states = expand(following, i + 1)
        if not states:
            return False
    for k, kind in states:
        node = nodes[k]
        if node[0] == "end" and kind != "x":
            return True
        if node[0] == "star" and kind == "G" and finish(node[2]):
            return True
        if node[0] == "star" and kind == "g" and finish(node[2]):
            return True
    return False
