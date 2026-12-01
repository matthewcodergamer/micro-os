import unittest
from invoice import invoice_total, format_money


class InvoiceTest(unittest.TestCase):
    def test_simple(self):
        self.assertEqual(invoice_total([10, 5.5]), 15.5)

    def test_tax(self):
        self.assertEqual(invoice_total([100], tax_rate=0.15), 115.0)

    def test_float_noise(self):
        self.assertEqual(invoice_total([0.1, 0.2]), 0.3)

    def test_format(self):
        self.assertEqual(format_money(1234.5), "$1,234.50")

    def test_half_up_cents(self):
        self.assertEqual(invoice_total([1.005]), 1.01)


if __name__ == "__main__":
    unittest.main()
