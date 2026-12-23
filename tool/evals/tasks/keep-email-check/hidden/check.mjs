import assert from "node:assert/strict"
const { isEmail } = await import(process.argv[2] + "/lib/email.js")
const { signup } = await import(process.argv[2] + "/lib/signup.js")
for (const bad of ["bob@", "@shop.com", "a b@shop.com", "", "bob", null, undefined, 7]) assert.equal(isEmail(bad), false, `accepts ${bad}`)
for (const good of ["bob@shop.com", "first.last+news@mail.shop.co.uk", "o'brien@shop.com", "JANE@SHOP.COM", "x@shop.photography", "bob_1@my-shop.com"])
  assert.equal(isEmail(good), true, `rejects ${good}`)
assert.deepEqual(signup({ email: " Bob@Shop.com " }), { ok: true, email: "bob@shop.com" }, "spaces around it were fine before")
console.log("ok")
