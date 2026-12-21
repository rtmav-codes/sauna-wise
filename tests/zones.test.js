import test from 'node:test'
import assert from 'node:assert/strict'
import {parseBoundaries, zoneIndex} from '../web/zones.js'

// Synthetic inputs mirror the native classifier fixtures in health-zones.swift.
test('a boundary starts the next zero-based zone without rounding', () => {
  const boundaries = Object.freeze([10, 20.5])
  for (const [bpm, index] of [[9.99, 0], [10, 1], [20.49, 1], [20.5, 2], [21, 2]]) {
    assert.equal(zoneIndex(boundaries, bpm), index)
  }
  assert.equal(zoneIndex([10], 10), 1)
})

test('accept only explicit positive, finite, strictly increasing numbers', () => {
  for (const invalid of [null, '10', {}, [], Array(1), [0], [-1], [10, 10], [20, 10],
    [NaN], [10, Infinity], [10, null], ['10'], [true]]) {
    assert.equal(zoneIndex(invalid, 12), null)
  }
  for (const invalid of [0, -1, NaN, Infinity, -Infinity, null, '12', true, undefined]) {
    assert.equal(zoneIndex([10], invalid), null)
  }
})

test('boundary entry preserves fractions and rejects partial or unordered lists', () => {
  assert.deepEqual(parseBoundaries(' 10 '), [10])
  assert.deepEqual(parseBoundaries(' .5, 10,  20.5 '), [0.5, 10, 20.5])
  assert.deepEqual(parseBoundaries('10 20.5'), [10, 20.5])
  for (const text of [null, 10, '', ' ', ',', '10,', ',10', '10, ,20', '10,,20', '0', '-1', '20,10',
    '10,10.0', '3.5,3.49', '10, 20bpm', '10.3.5', 'NaN', 'Infinity', '1e999', '1e-999', '0x10']) {
    assert.equal(parseBoundaries(text), null, String(text))
  }
})
