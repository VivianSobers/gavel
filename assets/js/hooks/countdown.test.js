import assert from "node:assert/strict"
import {test} from "node:test"
import Countdown from "./countdown.js"

test("ticks every 250 ms and reads an extended deadline on update", t => {
  t.mock.timers.enable({apis: ["Date", "setInterval"], now: 1000})
  const hook = {...Countdown, el: {dataset: {endsAt: "62001"}, textContent: ""}}

  hook.mounted()
  assert.equal(hook.el.textContent, "Ends in 1m 02s")
  t.mock.timers.tick(249)
  assert.equal(hook.el.textContent, "Ends in 1m 02s")
  t.mock.timers.tick(1)
  assert.equal(hook.el.textContent, "Ends in 1m 01s")

  hook.el.dataset.endsAt = "3601250"
  hook.updated()
  assert.equal(hook.el.textContent, "Ends in 1h 00m 00s")
  t.mock.timers.tick(3600000)
  assert.equal(hook.el.textContent, "Closing...")
  t.mock.timers.tick(1000)
  assert.equal(hook.el.textContent, "Closing...")
  hook.destroyed()
})

test("stops ticking when the element is destroyed", t => {
  t.mock.timers.enable({apis: ["Date", "setInterval"], now: 1000})
  const hook = {...Countdown, el: {dataset: {endsAt: "31000"}, textContent: ""}}

  hook.mounted()
  assert.equal(hook.el.textContent, "Ends in 30s")
  hook.destroyed()
  t.mock.timers.tick(1000)
  assert.equal(hook.el.textContent, "Ends in 30s")
})
