"""Force valid UTF-8 scalars to be split across separate OS pipe writes."""
import os
import time

for value in "中文🙂é𝄞编辑器\n".encode("utf-8"):
    os.write(1, bytes([value]))
    time.sleep(0.015)
