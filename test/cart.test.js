import { strict as assert } from 'node:assert'
import { test } from 'node:test'
import { calculateCartTotal } from '../src/cart.js'

test('an empty cart costs zero', () => {
  assert.equal(calculateCartTotal([]), 0)
})

test('cart total handles decimal prices returned as strings and item quantities', () => {
  const cart = [
    { unit_price: '125.50', quantity: 2 },
    { unit_price: 19.75, quantity: 3 },
  ]
  assert.equal(calculateCartTotal(cart), 310.25)
})
