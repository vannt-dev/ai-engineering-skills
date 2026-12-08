---
max_turns: 6
timeout_seconds: 180
---

Add a `--verbose` flag to this small Python script so that it prints each file name before processing it. Reply with the change as a unified diff. This workspace holds no project files.

```python
import sys

for name in sys.argv[1:]:
    process(name)
```
