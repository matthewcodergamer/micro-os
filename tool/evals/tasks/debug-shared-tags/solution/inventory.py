class Item:
    def __init__(self, name, tags=None):
        self.name = name
        self.tags = list(tags) if tags is not None else []


def new_item(name, tags=None):
    return Item(name, tags)


def tag(item, label):
    if label not in item.tags:
        item.tags.append(label)
    return item
