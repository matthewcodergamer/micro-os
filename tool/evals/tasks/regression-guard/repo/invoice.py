def invoice_total(amounts, tax_rate=0.0):
    subtotal = sum(amounts)
    total = subtotal * (1 + tax_rate)
    return round(total, 2)


def format_money(value):
    return f"${value:,.2f}"
