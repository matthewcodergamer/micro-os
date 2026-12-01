export async function saveAll(records, write) {
  let count = 0
  for (const record of records) {
    await write(record)
    count++
  }
  return `saved ${count} records`
}
