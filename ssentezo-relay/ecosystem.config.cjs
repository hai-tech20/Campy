module.exports = {
  apps: [
    {
      name: 'ssentezo-relay',
      script: 'start.js',
      cwd: '/opt/ssentezo-relay',
      interpreter: '/usr/bin/node',
      node_args: '--env-file=/etc/ssentezo-relay.env',
      env: {
        NODE_ENV: 'production',
        HOST: '127.0.0.1',
        PORT: '3000',
      },
      autorestart: true,
      max_restarts: 5,
      restart_delay: 1000,
      max_memory_restart: '256M',
    },
  ],
};
