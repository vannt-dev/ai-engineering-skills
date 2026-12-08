---
max_turns: 6
timeout_seconds: 180
---

This function returns the wrong total when the discount is 100%. Fix the bug; the result is meant to change. Reply with the corrected function only. This workspace holds no project files.

```ts
function total(price: number, discountPercent: number) {
  return price - (price * discountPercent) / 10;
}
```
