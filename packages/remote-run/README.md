# remote-run

Runs a Bash script from standard input on one or more hosts over ssh.

```sh
remote-run build-host <<'EOF'
cd ~/project
rm -rf build/*.o
make -j8
EOF
```

The script arrives as written. It is not quoted a second time, and it always runs in Bash, whatever the login shell on the host is. Zsh, for example, skips a whole command when one of its patterns matches nothing.

## Install

```sh
mkdir -p ~/.local/bin
curl -fsSL https://raw.githubusercontent.com/uppercut-labs/bash-kit/remote-run@1.0.1/packages/remote-run/remote-run -o ~/.local/bin/remote-run
chmod +x ~/.local/bin/remote-run
```

Install it on the machine you run it from. The hosts need only Bash and an ssh server.

## Use

```text
remote-run [-t seconds] [-C directory] [-o ssh-option]... host... [-- argument...] < script
```

| Option | Meaning |
| --- | --- |
| `-t seconds` | End the script after this long. The default is 600, and 0 means no limit |
| `-C directory` | Run in this directory on the host. Quote `'~/project'` so your own shell leaves it alone |
| `-o option` | An ssh option, as in `ssh -o` |
| `-- argument...` | Arguments for the script, as `"$1"` and so on |

With several hosts the script runs on all of them at the same time. Each line of output starts with the host's name, and a line for each host at the end gives its exit status:

```text
$ remote-run alpha beta <<< 'df -h / | tail -1'
alpha: /dev/disk3s1  228G   18G   63G  23% /
beta: /dev/disk3s1  228G   12G   39G  24% /
remote-run: alpha: exit 0
remote-run: beta: exit 0
```

| Exit status | Meaning |
| --- | --- |
| The script's own | With several hosts, the first that is not 0, in the order the hosts were given |
| 2 | Wrong usage |
| 124 | The time limit ended the script |
| 125 | The script was not run, for example because the directory is missing or only part of the script arrived |
| 130 | `remote-run` was interrupted |
| 255 | ssh failed |

## When a script ends

- Processes the script leaves in the background are ended with it. For something that should keep running, use [`background-job`](../background-job).
- The script also ends when `remote-run` is interrupted or killed, or when the connection closes.
- Ending means a TERM signal to the script's process group and, two seconds later, a KILL. A process that moved to a group of its own keeps running.

## Limits

- A command that becomes root, as with `sudo`, takes no signal from you, so a limit cannot end it. `remote-run` then ends all the same and names the process that still runs on the host. Put the limit inside, for example with `sudo timeout`, where the host has it.
- The script's standard input is empty. Copy files with `scp` or `rsync` first.
- ssh runs with `BatchMode=yes`, so a host that needs a password fails instead of asking. A connection that stops answering is given up after about 45 seconds.
- The script is a private temporary file on each host while it runs. Don't put a password or key in it.

## License

MIT
