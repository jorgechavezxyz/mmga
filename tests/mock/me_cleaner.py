# Mock me_cleaner (deliberately no shebang and not executable, like a .py
# file mmga must run with python3): "-t -r -O out in" -> a truncated copy.
import os, sys
args = sys.argv[1:]
out = args[args.index("-O") + 1]
src = [a for i, a in enumerate(args) if not a.startswith("-") and args[i - 1] != "-O"][-1]
with open(src, "rb") as f:
    data = f.read(int(os.environ.get("MOCK_ME_SIZE", "94208")))
with open(out, "wb") as f:
    f.write(data)
