const TRIES = 3

function readOrder(source, id, tries, callback) {
  source.read(id, (error, order) => {
    if (error && error.retry && tries > 1) return readOrder(source, id, tries - 1, callback)
    callback(error, order)
  })
}

function total(order) {
  return order.lines.reduce((sum, line) => sum + line.cents * line.count, 0)
}

export function runImport({ source, sink, limit = 3 }, callback) {
  function finish(error, report) {
    source.close((closeError) => callback(error || closeError, error || closeError ? undefined : report))
  }

  source.list((error, ids) => {
    if (error) return finish(error)
    const orders = new Array(ids.length)
    const failed = []
    let next = 0
    let running = 0
    let done = 0

    function write() {
      const read = orders.filter(Boolean)
      const report = { orders: read, failed, cents: read.reduce((sum, order) => sum + order.cents, 0) }
      sink.write(report, (error) => finish(error, report))
    }

    function more() {
      if (done === ids.length) return write()
      while (running < limit && next < ids.length) start(next++)
    }

    function start(index) {
      running++
      readOrder(source, ids[index], TRIES, (error, order) => {
        running--
        done++
        if (error) failed.push(ids[index])
        else orders[index] = { id: ids[index], customer: order.customer, cents: total(order) }
        more()
      })
    }

    more()
  })
}
