const { createReadStream, createWriteStream, readFileSync } = require("node:fs");
const { pipeline } = require("node:stream/promises");
const { constants, createBrotliCompress, createGzip } = require("node:zlib");

async function main() {
  const files = JSON.parse(readFileSync(0, "utf8"));
  for (const file of files) {
    await Promise.all([
      pipeline(
        createReadStream(file),
        createBrotliCompress({ params: { [constants.BROTLI_PARAM_QUALITY]: 9 } }),
        createWriteStream(file + ".br"),
      ),
      pipeline(
        createReadStream(file),
        createGzip({ level: 9 }),
        createWriteStream(file + ".gz"),
      ),
    ]);
  }
}

main().catch(error => {
  console.error(error.message);
  process.exitCode = 1;
});
