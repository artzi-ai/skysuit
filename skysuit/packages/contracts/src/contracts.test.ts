import test from "node:test";
import assert from "node:assert/strict";
import { DriverUnavailableError } from "./index.js";

test("DriverUnavailableError names the driver, the capability and the remedy", () => {
  const err = new DriverUnavailableError("null", "screenshot", "install a driver plugin");
  assert.equal(err.driverId, "null");
  assert.equal(err.name, "DriverUnavailableError");
  assert.match(err.message, /driver null: screenshot is not available — install a driver plugin/);
});
