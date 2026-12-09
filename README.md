This script was inspired by an article on [The cost of ephemeral communication](https://blog.discourse.org/2025/10/the-cost-of-ephemeral-communication/), and the concern that a significant amount of valuable communication and research in a Discord community could completely disappear without any recourse.

This script uses the [DiscordChatExporter](https://github.com/Tyrrrz/DiscordChatExporter) CLI to fetch messages and assets.
Content is saved to the `\exports\` folder, and is hosted via docker containers running the the [DiscordChatExporter-Frontend](https://github.com/slatinsky/DiscordChatExporter-frontend/) on a local server.
Each run incrementally refreshes the data by downloading everything in between the last downloaded message and the most recent message.

**main.ps1** is the entry point that calls the scripts to download content (**update-exports.ps1**) and update the docker container to show the most recent content (**update-docker.ps1**). The scripts require the following variables set in a `.env` file located in the root directory.
``` env
# Required for update-exports.ps1
Token= [discord bot token]
CliPath= [path to DCE CLI exe]

# Required for update-docker.ps1
SshHost= [server_user@server_address]
KeyPath= [path for ssh key file]
```

`update-docker.ps1` restarts the existing `discord-frontend-public-1` and `discord-frontend-nam-internal-1` containers over SSH; it does not require a compose file on the server.
