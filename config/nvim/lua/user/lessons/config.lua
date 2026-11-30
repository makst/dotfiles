-- :Lessons, the lessons reader (user/lessons/lessons): the lessons the lesson review proposed at the end of earlier
-- sessions, in a list beside a reader, to add, reword or drop. The shell's agent_lessons (zsh/functions/agent.zsh)
-- opens nvim with it. Loaded by user/lessons/init.lua.
vim.api.nvim_create_user_command('Lessons', function() require('user.lessons.lessons').open() end,
  { desc = 'The waiting lessons from earlier sessions: add, reword or drop each' })
