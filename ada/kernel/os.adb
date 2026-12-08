with Board;      use Board;
with Devices;
with Network;
with Components; use Components;
with Interfaces; use Interfaces;
package body OS is
   Release_Key : Key with
      Import,
      Convention    => C,
      External_Name => "stone_release_key";
   Test_Key : Key with
      Import,
      Convention    => C,
      External_Name => "stone_test_key";
   function EL return U64 with
      Import,
      Convention    => C,
      External_Name => "stone_el";
   function ESR return U64 with
      Import,
      Convention    => C,
      External_Name => "stone_esr";
   function SPSR return U64 with
      Import,
      Convention    => C,
      External_Name => "stone_spsr";
   function FAR return U64 with
      Import,
      Convention    => C,
      External_Name => "stone_far";
   function ELR return U64 with
      Import,
      Convention    => C,
      External_Name => "stone_elr";
   procedure MMU with
      Import,
      Convention    => C,
      External_Name => "stone_mmu";
   procedure Enter_User with
      Import,
      Convention    => C,
      External_Name => "stone_enter_user",
      No_Return;
   Seen, Reporting_Fault : Boolean := False;
   procedure Park with Import, Convention => C, External_Name => "stone_native_park", No_Return;
   procedure Main (Profile, RAM : U64) is
   begin
      Board.Initialize (Profile, RAM);
      if Phone_Port then
         Console ("Stone OS | Qualcomm Alor | Ada kernel EL");
      else
         Console ("Stone OS | AArch64 QEMU virt | Ada kernel EL");
      end if;
      Num (EL / 4);
      Line ("");
      if EL /= 4 then
         Stop;
      end if;
      if Profile = 0 then
         MMU;
      end if;
      if not Phone_Port then
         Devices.Initialize;
         Network.Initialize;
      end if;
      Enter_User;
   end Main;
   procedure Panic is
   begin
      Line ("PANIC Ada runtime check");
      Stop;
   end Panic;
   procedure Fault is
      E : constant U64 := ESR;
   begin
      if Reporting_Fault or else not Console_Ready then
         Park;
      end if;
      Reporting_Fault := True;
      Console ("FAULT ec=0x");
      Num (Shift_Right (E, 26), 16);
      Console (" status=0x");
      Num (E and 63, 16);
      Console (" addr=0x");
      Num (FAR, 16);
      Console (" pc=0x");
      Num (ELR, 16);
      Line ("");
      Stop;
   end Fault;
   function Update (Op, Endpoint : U64) return U64 is
      Header, Selected, Candidate, Raw, Readback : Sector;
      M                                          : Manifest;
      Active                                     : Natural := 3;
      Version                                    : U64     := 0;
      Have, Conflicted                           : Boolean := False;
      function Error (S : String) return U64 is
      begin
         Console ("updates: ");
         Line (S);
         return 1;
      end Error;
   begin
      if Phone_Port then
         return Error ("component storage unavailable on this board");
      end if;
      if Release_Key = Test_Key then
         return Error ("release and test keys must differ");
      end if;
      if not Devices.Has_Disk or else not Devices.Read_Sector (0, Header) then
         return Error ("disk header read");
      end if;
      if not Valid_Disk_Header (Header) then
         return Error ("unrecognized component disk");
      end if;
      for I in 2 .. 3 loop
         if not Devices.Read_Sector (I, Raw) then
            return Error ("component slot read");
         end if;
         if Installed (Raw, Release_Key, Test_Key) then
            declare
               Generation : constant U64 := Number (Raw, 32, 8);
            begin
               if Generation > Version then
                  Version  := Generation;
                  Active   := I;
                  Selected := Raw;
               elsif Generation = Version and then Raw /= Selected then
                  Conflicted := True;
               end if;
            end;
         end if;
      end loop;
      if Conflicted then
         Console ("updates: conflicting approved components at generation ");
         Num (Version);
         Line ("");
      end if;
      if Op = 1 then
         if not Devices.Read_Sector (1, Candidate) then
            return Error ("staged package read");
         end if;
         Have := Candidate /= (Candidate'Range => 0);
      elsif Op = 5 then
         if not Network.Get (Endpoint, "/channel.manifest", M) then
            return 1;
         end if;
         if not Offer_OK (M, Release_Key, Test_Key) then
            return Error ("release or test signature rejected");
         end if;
         if Number (M, 32, 8) <= Version then
            Line ("updates: generation already active or older");
         else
            Console ("updates: release and test signatures verified for generation ");
            Num (Number (M, 32, 8));
            Line ("");
            if not Network.Get (Endpoint, Blob_Path (M), Raw) then
               return 1;
            end if;
            if not Join (Raw, M, Release_Key, Test_Key, Candidate) then
               return Error ("downloaded component rejected");
            end if;
            Have := True;
         end if;
      end if;
      if Have then
         if not Installed (Candidate, Release_Key, Test_Key) then
            Line ("updates: rejected invalid package");
         elsif Number (Candidate, 32, 8) <= Version then
            Line ("updates: generation already active or older");
         elsif not Devices.Supports_Flush then
            return Error ("storage flush unavailable");
         else
            Active := 5 - Active;
            if not Devices.Write_Sector (Active, Candidate) then
               return Error ("component write");
            end if;
            if not Devices.Flush then
               return Error ("component flush failed; check status before retrying");
            end if;
            if not Devices.Read_Sector (Active, Readback)
              or else Readback /= Candidate
              or else not Installed (Readback, Release_Key, Test_Key)
            then
               return Error ("component readback failed; check status before retrying");
            end if;
            Conflicted := False;
            Selected := Readback;
            Version  := Number (Selected, 32, 8);
            Console ("updates: installed signed motd generation ");
            Num (Version);
            Line ("");
         end if;
      end if;
      -- Keep the conflicting version as the update floor until the checks above finish.
      if Conflicted then
         Version := 0;
      end if;
      Console ("active motd [");
      Num (Version);
      Console ("]: ");
      if Version = 0 then
         Line ("Stone OS development");
      else
         for I in 42 .. 41 + Natural (Number (Selected, 40, 2)) loop
            Console ((1 => Character'Val (Selected (I))));
         end loop;
         Line ("");
      end if;
      return 0;
   end Update;
   function Dispatch (Op, Value : U64) return U64 is
   begin
      if Shift_Right (ESR, 26) /= 16#15# or else (SPSR and 15) /= 0 then
         Fault;
      end if;
      if not Seen then
         Seen := True;
         Line ("kernel: first syscall from EL0");
      end if;
      case Op is
         when 0 =>
            if Value in 8 | 10 | 32 .. 126 then
               Console ((1 => Character'Val (Value)));
            end if;
            return 0;
         when 1 | 4 | 5 =>
            return Update (Op, Value);
         when 2 =>
            if Park_On_Halt then
               Line ("kernel: halted");
            else
               Line ("kernel: shutdown");
            end if;
            Stop;
         when 3 =>
            return Input;
         when others =>
            return U64'Last;
      end case;
   end Dispatch;
end OS;
