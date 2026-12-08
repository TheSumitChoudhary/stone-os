with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO;      use Ada.Text_IO;
procedure Stone_Phone_Check is
   procedure Check is
      -- One value per line from a single ADB shell per make phone-check.
      Device   : constant String := Get_Line;
      SKU      : constant String := Get_Line;
      Board    : constant String := Get_Line;
      Slot     : constant String := Get_Line;
      Locked   : constant String := Get_Line;
      State    : constant String := Get_Line;
      Verified : constant String := Get_Line;
   begin
      Set_Exit_Status (Failure);
      if not End_Of_File then
         Put_Line ("Incomplete or unexpected Android identity record.");
      elsif Device /= "blanc" or else SKU /= "XT2651-2" or else Board /= "canoe" then
         Put_Line ("Unrecognized device, SKU or platform.");
      elsif Slot /= "_a" and then Slot /= "_b" then
         Put_Line ("Active A/B slot unknown.");
      else
         Put_Line ("Motorola Razr Fold XT2651-2 / blanc / canoe, slot " & Slot (2));
         if Locked = "1" and State = "locked" and Verified = "green" then
            Put_Line ("Android reports a locked bootloader and green verified boot.");
            Set_Exit_Status (Success);
         elsif Locked = "0" and State = "unlocked" and Verified = "orange" then
            Put_Line ("Android reports an unlocked bootloader.");
            Set_Exit_Status (Success);
         else
            Put_Line ("Boot trust state unknown or inconsistent.");
         end if;
         Put_Line ("Native Stone OS phone release unavailable.");
      end if;
   end Check;
begin
   Check;
exception
   when End_Error =>
      Put_Line ("Incomplete Android identity record.");
      Set_Exit_Status (Failure);
end Stone_Phone_Check;
