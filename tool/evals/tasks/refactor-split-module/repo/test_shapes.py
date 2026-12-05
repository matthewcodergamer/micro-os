import unittest
import math
import shapes
from shapes import Circle, Rectangle, Square, total_area


class ShapesTest(unittest.TestCase):
    def test_areas(self):
        self.assertAlmostEqual(Circle(1).area(), math.pi)
        self.assertEqual(Rectangle(2, 3).area(), 6)
        self.assertEqual(Square(4).area(), 16)

    def test_total(self):
        self.assertAlmostEqual(total_area([Square(1), Rectangle(1, 2)]), 3)

    def test_module_access(self):
        self.assertIs(shapes.Circle, Circle)
        self.assertTrue(issubclass(Square, Rectangle))


if __name__ == "__main__":
    unittest.main()
