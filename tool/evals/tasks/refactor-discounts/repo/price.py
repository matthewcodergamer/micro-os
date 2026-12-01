def bronze_price(amount, coupon=None):
    discount = 0.05
    if coupon == "EXTRA":
        discount += 0.05
    total = amount * (1 - discount)
    if total < 0:
        total = 0
    return round(total, 2)


def silver_price(amount, coupon=None):
    discount = 0.10
    if coupon == "EXTRA":
        discount += 0.05
    total = amount * (1 - discount)
    if total < 0:
        total = 0
    return round(total, 2)


def gold_price(amount, coupon=None):
    discount = 0.20
    if coupon == "EXTRA":
        discount += 0.05
    total = amount * (1 - discount)
    if total < 0:
        total = 0
    return round(total, 2)
