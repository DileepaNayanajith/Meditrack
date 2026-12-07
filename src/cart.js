export function calculateCartTotal(cart) {
  return cart.reduce((total, item) => total + Number(item.unit_price) * item.quantity, 0)
}
