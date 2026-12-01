from decimal import Decimal, ROUND_HALF_UP


def invoice_total(amounts, tax_rate=0.0):
    subtotal = sum((Decimal(str(a)) for a in amounts), Decimal(0))
    total = subtotal * (1 + Decimal(str(tax_rate)))
    return float(total.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))


def format_money(value):
    return f"${value:,.2f}"
