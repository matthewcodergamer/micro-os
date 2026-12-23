import struct

DEPTH = 100


class WireError(ValueError):
    def __init__(self, reason, offset):
        super().__init__(f"{reason} at byte {offset}")
        self.offset = offset


def varint(number):
    out = bytearray()
    while number > 127:
        out.append(number & 127 | 128)
        number >>= 7
    out.append(number)
    return out


def encode(value):
    out = bytearray()
    write(out, value, 0)
    return bytes(out)


def write_text(out, text):
    data = text.encode("utf-8")  # UnicodeEncodeError is a ValueError
    out.append(5)
    out += varint(len(data))
    out += data


def write(out, value, depth):
    if value is None:
        out.append(0)
    elif value is False:
        out.append(1)
    elif value is True:
        out.append(2)
    elif isinstance(value, int):
        value = int(value)
        out.append(3)
        out += varint(value * 2 if value >= 0 else -value * 2 - 1)
    elif isinstance(value, float):
        out.append(4)
        out += struct.pack(">d", value)
    elif isinstance(value, str):
        write_text(out, value)
    elif isinstance(value, (bytes, bytearray, memoryview)):
        data = bytes(value)
        out.append(6)
        out += varint(len(data))
        out += data
    elif isinstance(value, (list, tuple, dict)):
        if depth == DEPTH:
            raise ValueError("too deeply nested")
        if isinstance(value, dict):
            for key in value:
                if not isinstance(key, str):
                    raise TypeError(f"a key must be a str, not {type(key).__name__}")
            out.append(8)
            out += varint(len(value))
            for _, key in sorted((key.encode("utf-8"), key) for key in value):
                write_text(out, key)
                write(out, value[key], depth + 1)
        else:
            out.append(7)
            out += varint(len(value))
            for item in value:
                write(out, item, depth + 1)
    else:
        raise TypeError(f"cannot encode {type(value).__name__}")


class Reader:
    def __init__(self, data):
        self.data = data
        self.at = 0

    def byte(self):
        if self.at >= len(self.data):
            raise WireError("the input ends too early", len(self.data))
        self.at += 1
        return self.data[self.at - 1]

    def varint(self):
        start = self.at
        while self.byte() & 128:
            pass
        part = self.data[start : self.at]
        if len(part) > 1 and part[-1] == 0:
            raise WireError("a number is longer than it needs to be", start)
        number = 0
        for byte in reversed(part):
            number = number << 7 | byte & 127
        return number

    def take(self, size):
        if size > len(self.data) - self.at:
            raise WireError("the input ends too early", len(self.data))
        self.at += size
        return self.data[self.at - size : self.at]

    def text(self):
        size = self.varint()
        start = self.at
        raw = self.take(size)
        try:
            return raw, raw.decode("utf-8")
        except UnicodeDecodeError:
            raise WireError("invalid UTF-8", start) from None

    def value(self, depth):
        at = self.at
        tag = self.byte()
        if tag == 0:
            return None
        if tag in (1, 2):
            return tag == 2
        if tag == 3:
            number = self.varint()
            return -(number + 1 >> 1) if number & 1 else number >> 1
        if tag == 4:
            return struct.unpack(">d", self.take(8))[0]
        if tag == 5:
            return self.text()[1]
        if tag == 6:
            return self.take(self.varint())
        if tag not in (7, 8):
            raise WireError("unknown tag", at)
        if depth == DEPTH:
            raise WireError("too deeply nested", at)
        count = self.varint()
        if count * (tag - 6) > len(self.data) - self.at and tag == 7:
            raise WireError("the input ends too early", len(self.data))
        if tag == 7:
            return [self.value(depth + 1) for _ in range(count)]
        result = {}
        last = None
        for _ in range(count):
            at = self.at
            if self.byte() != 5:
                raise WireError("a key is not text", at)
            raw, key = self.text()
            if last is not None and raw <= last:
                raise WireError("keys out of order", at)
            last = raw
            result[key] = self.value(depth + 1)
        return result


def decode(data):
    reader = Reader(bytes(data))
    value = reader.value(0)
    if reader.at < len(reader.data):
        raise WireError("bytes after the value", reader.at)
    return value
