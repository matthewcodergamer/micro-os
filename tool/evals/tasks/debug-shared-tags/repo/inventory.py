class Item:
    def __init__(self, name, tags=[]):
        self.name = name
        self.tags = tags


def new_item(name, tags=[]):
    return Item(name, tags)


def tag(item, label):
    if label not in item.tags:
        item.tags.append(label)
    return item
