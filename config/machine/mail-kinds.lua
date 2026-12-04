-- This Mac's own say on which senders' mail is Feed, Paper trail or inbox (docs/himalaya.md, "Going through a
-- mailbox"): setup_machine copies this file to ~/.config/dotfiles/mail-kinds.lua, where nvim's mail
-- (config/nvim/lua/user/himalaya/mail.lua) reads it, and M on a mail adds to it (its picker's first three
-- entries, `Feed: all mail from …`), so each Mac keeps its own. One line each, { address, kind }: the sender's
-- address, and 'feed' (newsletters, digests, marketing), 'paper' (receipts, invoices, orders, bookings) or
-- 'inbox' (people and alerts: in neither). A line wins over the rule in user/himalaya/senders.lua (kind), the
-- last line of an address over an earlier one. M adds its line before the closing brace: keep that on a line
-- of its own. checks/nvim.lua ("kinds") checks this starting file.
return {
}
