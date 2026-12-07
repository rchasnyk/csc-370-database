USE `Inventory`;

# Transactions (run as root)

# Sign out: Alice (level 1) signs out the Projector (level 1)
CALL SignOutItem(4, 1, 'Projector signed out by Alice');
SELECT ID, Name, IsAvailable FROM Items WHERE ID = 4;

# Sign out fails: Projector is already signed out, nothing is added
CALL SignOutItem(4, 2, 'Projector signed out by Bob');
SELECT * FROM ItemHistory WHERE Item_ID = 4 ORDER BY EntryID;

# Sign out fails: Alice does not have access level 3 for the Microscope
CALL SignOutItem(3, 1, 'Microscope signed out by Alice');
SELECT ID, Name, IsAvailable FROM Items WHERE ID = 3;

# Sign in: Projector is available again
CALL SignInItem(4);
SELECT ID, Name, IsAvailable FROM Items WHERE ID = 4;

# Move: location and history are updated together
CALL MoveItem(4, 302, 2);
SELECT ID, Name, Room_number, Building_ID FROM Items WHERE ID = 4;
SELECT * FROM ItemHistory WHERE Item_ID = 4 ORDER BY EntryID;

# Move fails: room does not exist, nothing changes
CALL MoveItem(4, 999, 2);
SELECT ID, Name, Room_number, Building_ID FROM Items WHERE ID = 4;

# Transfer fails: Alice (level 1) cannot own the Printer (level 2)
CALL TransferItem(2, 1);
SELECT ID, Name, Owner_id FROM Items WHERE ID = 2;

# Add Alice to Staff, now the transfer works
CALL AddOwnerToGroup(1, 2);
CALL TransferItem(2, 1);
SELECT ID, Name, Owner_id FROM Items WHERE ID = 2;

# Remove fails: Alice still needs Staff access for the Printer
CALL RemoveOwnerFromGroup(1, 2);
SELECT * FROM OwnerGroups WHERE Owner_ID = 1;

# Security

SHOW GRANTS FOR 'student_user'@'%';
SHOW GRANTS FOR 'employee_user'@'%';
SHOW GRANTS FOR 'admin_user'@'%';

# Log in as student_user (password student_pw):
# SELECT * FROM Level1Items;            -- works, only level 1 items
# CALL SignOutItem(4, 1, 'test');        -- works
# CALL SignInItem(4);                    -- works
# SELECT * FROM Items;                   -- denied
# DELETE FROM Items WHERE ID = 1;        -- denied
# CALL MoveItem(1, 250, 1);              -- denied

# Log in as employee_user (password employee_pw):
# SELECT * FROM Level2Items;            -- works, level 1 and 2 items
# CALL MoveItem(1, 250, 1);              -- works
# UPDATE Items SET Item_Value = 0;       -- denied
# CALL AddOwnerToGroup(4, 3);            -- denied

# Log in as admin_user (password admin_pw):
# CALL AddOwnerToGroup(2, 3);            -- works
# CALL RemoveOwnerFromGroup(2, 3);       -- works
