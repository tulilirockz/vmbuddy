#!/usr/bin/env python3
# -*- encoding: UTF-8 -*-

# PYTHON_ARGCOMPLETE_OK
import sys
import src.vmbuddy as vmbuddy


# A convenience wrapper for running vmbuddy from the git repository. This
# script is not part of the python packaging, so don't add more logic here!
if __name__ == "__main__":
    sys.exit(vmbuddy.main(sys.argv))
