#!/bin/bash
valgrind --leak-check=full --track-origins=yes --trace-malloc=yes $1
