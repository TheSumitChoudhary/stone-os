with Ada.Command_Line; use Ada.Command_Line;
with Ada.Directories;
with Ada.Text_IO;
with Ada.Exceptions;
with GNAT.OS_Lib;
with Interfaces.C;
with Components;       use Components;
with Signing;          use Signing;
with Stone_Types;      use Stone_Types;
procedure Stone_Release is
   use Interfaces.C;
   use type U64;
   function Open_C (Path : Address; Flags, Mode : int) return int with
      Import,
      Convention    => C,
      External_Name => "open";
   function IO_Read (FD : int; Dest : Address; Size : size_t) return long with
      Import,
      Convention    => C,
      External_Name => "read";
   function IO_Write (FD : int; Src : Address; Size : size_t) return long with
      Import,
      Convention    => C,
      External_Name => "write";
   function Seek (FD : int; Offset : long; Whence : int) return long with
      Import,
      Convention    => C,
      External_Name => "lseek";
   function Sync (FD : int) return int with
      Import,
      Convention    => C,
      External_Name => "fsync";
   function Lock (FD, Mode : int) return int with
      Import,
      Convention    => C,
      External_Name => "flock";
   procedure Close (FD : int) with
      Import,
      Convention    => C,
      External_Name => "close";
   function Open_File (Path : String; Flags : int; Mode : int := 0) return int is
      S : constant String := Path & ASCII.NUL;
      F : constant int    := Open_C (S'Address, Flags, Mode);
   begin
      if F < 0 then
         raise Constraint_Error with "cannot open " & Path;
      end if;
      return F;
   end Open_File;
   procedure Require (OK : Boolean; Message : String) is
   begin
      if not OK then
         raise Constraint_Error with Message;
      end if;
   end Require;
   procedure Read_Into (F : int; Data : out Bytes) is
      I : Natural := Data'First;
      N : long;
   begin
      while I <= Data'Last loop
         N := IO_Read (F, Data (I)'Address, size_t (Data'Last - I + 1));
         Require (N > 0, "short read");
         I := I + Natural (N);
      end loop;
   end Read_Into;
   procedure Write_All (F : int; Data : Bytes) is
      I : Natural := Data'First;
      N : long;
   begin
      while I <= Data'Last loop
         N := IO_Write (F, Data (I)'Address, size_t (Data'Last - I + 1));
         Require (N > 0, "short write");
         I := I + Natural (N);
      end loop;
      Require (Sync (F) = 0, "file sync failed");
   end Write_All;
   procedure Check_File (F : int; Size : Natural) is
   begin
      Require
        (GNAT.OS_Lib.Is_Regular_File ("/proc/self/fd/" & Decimal (U64 (F))),
         "expected regular file");
      Require (Seek (F, 0, 2) = long (Size) and then Seek (F, 0, 0) = 0, "unexpected file length");
   end Check_File;
   procedure Read_File (Path : String; Data : out Bytes) is
      F : constant int := Open_File (Path, 2048);
   begin
      Check_File (F, Data'Length);
      Read_Into (F, Data);
      Close (F);
   exception
      when others =>
         Close (F);
         raise;
   end Read_File;
   procedure Create (Path : String; Data : Bytes; Private_File : Boolean := False) is
      F : constant int := Open_File (Path, 1 + 64 + 128, (if Private_File then 8#600# else 8#644#));
   begin
      Write_All (F, Data);
      Close (F);
   exception
      when others =>
         Close (F);
         raise;
   end Create;
   procedure Keygen (Dir : String) is
      Seed   : Key;
      FD     : int;
      Pub    : constant String := Dir & "/dev.pub";
      Secret : constant String := Dir & "/dev.secret";
   begin
      Ada.Directories.Create_Path (Dir);
      FD := Open_File (Dir, 0);
      Require (Lock (FD, 2) = 0, "key directory lock failed");
      Require
        (not Ada.Directories.Exists (Pub) and then not GNAT.OS_Lib.Is_Symbolic_Link (Pub),
         "development public key already exists");
      if Ada.Directories.Exists (Secret) then
         Read_File (Secret, Seed);
      else
         Random_Seed (Seed);
         Create (Secret, Seed, True);
      end if;
      Create (Pub, Public_Key (Seed));
      Require (Sync (FD) = 0, "key directory sync failed");
      Close (FD);
   end Keygen;
   function Generation (S : String) return U64 is
      V     : U64 := 0;
      Digit : U64;
   begin
      for C of S loop
         Require (C in '0' .. '9', "invalid generation");
         Digit := U64 (Character'Pos (C) - 48);
         Require (V <= (U64'Last - Digit) / 10, "generation exceeds u64");
         V := V * 10 + Digit;
      end loop;
      return V;
   end Generation;
   Raw, Bundle : Sector;
   Seed, PK    : Key;
   N           : Note;
   M           : Manifest;
begin
   if Argument_Count = 2 and then Argument (1) = "keygen" then
      Keygen (Argument (2));
   elsif Argument_Count = 2 and then Argument (1) = "disk" then
      declare
         D : Bytes (0 .. 4095) := (others => 0);
      begin
         Put_Text (D, 0, Disk_Magic);
         Create (Argument (2), D);
      end;
   elsif Argument_Count = 5 and then Argument (1) = "pack" then
      Read_File (Argument (2), Seed);
      Require (Encode (Generation (Argument (3)), Argument (4), Raw), "invalid component");
      Raw (448 .. 511) := Sign (Seed, Raw (0 .. 447));
      Require (Raw_Valid (Raw, Public_Key (Seed)), "signature verification failed");
      Create (Argument (5), Raw);
   elsif Argument_Count = 4 and then Argument (1) = "release-note" then
      Read_File (Argument (2), Seed);
      Read_File (Argument (3), Raw);
      Require (Raw_Valid (Raw, Public_Key (Seed)), "invalid release package");
      N (0 .. 71)   := Describe (Raw);
      N (72 .. 135) := Sign (Seed, N (0 .. 71));
      Create (Argument (4), N);
   elsif Argument_Count = 6 and then Argument (1) = "sign-qualification" then
      Read_File (Argument (2), Seed);
      Read_File (Argument (3), PK);
      Read_File (Argument (4), Raw);
      Read_File (Argument (5), N);
      M (0 .. 135)   := N;
      M (136 .. 199) := Sign (Seed, N);
      Require (Join (Raw, M, PK, Public_Key (Seed), Bundle), "invalid qualification inputs");
      Create (Argument (6), Bundle);
   elsif Argument_Count = 3 and then Argument (1) = "stage" then
      Read_File (Argument (2), Raw);
      declare
         F      : constant int := Open_File (Argument (3), 2 + 2048);
         Header : Sector;
      begin
         Check_File (F, 4096);
         Read_Into (F, Header);
         Require (Matches (Header, 0, Disk_Magic), "unrecognized disk");
         Write_All (F, Raw);
         Close (F);
      end;
   else
      raise Constraint_Error
        with "usage: stone-release keygen | disk | pack | release-note | sign-qualification | stage";
   end if;
exception
   when E : others =>
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, Ada.Exceptions.Exception_Message (E));
      Set_Exit_Status (Failure);
end Stone_Release;
