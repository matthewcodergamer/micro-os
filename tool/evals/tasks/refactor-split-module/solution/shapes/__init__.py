from .circle import Circle
from .polygon import Rectangle, Square


def total_area(shapes):
    return sum(s.area() for s in shapes)


__all__ = ["Circle", "Rectangle", "Square", "total_area"]
