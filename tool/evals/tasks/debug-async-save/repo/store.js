export async function saveAll(records, write) {
  let count = 0
  records.forEach(async (record) => {
    await write(record)
    count++
  })
  return `saved ${count} records`
}
