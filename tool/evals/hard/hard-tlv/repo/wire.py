class WireError(ValueError):
    pass


def encode(value):
    raise NotImplementedError


def decode(data):
    raise NotImplementedError
