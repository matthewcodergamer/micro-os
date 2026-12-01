def _price(amount, discount, coupon):
    if coupon == "EXTRA":
        discount += 0.05
    total = max(amount * (1 - discount), 0)
    return round(total, 2)


def bronze_price(amount, coupon=None):
    return _price(amount, 0.05, coupon)


def silver_price(amount, coupon=None):
    return _price(amount, 0.10, coupon)


def gold_price(amount, coupon=None):
    return _price(amount, 0.20, coupon)
