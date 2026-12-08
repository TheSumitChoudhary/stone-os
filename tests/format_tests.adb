with Ada.Text_IO; use Ada.Text_IO;
with Components;  use Components;
with Signing;     use Signing;
with Stone_Types; use Stone_Types;
procedure Format_Tests is
   use type U64;
   use type U8;
   Seed, Test_Seed, Release_Key, Test_Key : Key;
   Raw, Changed, Bundle                   : Sector;
   M, Altered                             : Manifest;
   procedure Seal (R : in out Sector) is
   begin
      R (448 .. 511) := Sign (Seed, R (0 .. 447));
   end Seal;
   function Approve (R : Sector; QA : Key) return Manifest is
      X : Manifest;
   begin
      X (0 .. 71)    := Describe (R);
      X (72 .. 135)  := Sign (Seed, X (0 .. 71));
      X (136 .. 199) := Sign (QA, X (0 .. 135));
      return X;
   end Approve;
   S : String (1 .. 160);
begin
   Random_Seed (Seed);
   Random_Seed (Test_Seed);
   Release_Key := Public_Key (Seed);
   Test_Key    := Public_Key (Test_Seed);
   for I in S'Range loop
      S (I) := Character'Val (32 + (I - 1) mod 95);
   end loop;
   for L in S'Range loop
      pragma Assert (Encode (U64'Last, S (1 .. L), Raw));
      Seal (Raw);
      pragma Assert (Raw_Valid (Raw, Release_Key));
      pragma Assert
        (Number (Raw, 32, 8) = U64'Last
         and then Number (Raw, 40, 2) = U64 (L)
         and then Matches (Raw, 42, S (1 .. L)));
   end loop;
   Put_Line ("PASS all message lengths round-trip");
   pragma Assert
     (not Encode (0, "A", Raw)
      and then not Encode (1, "", Raw)
      and then not Encode (1, S & "x", Raw));
   for C in Character loop
      pragma Assert (Encode (1, (1 => C), Raw) = (Character'Pos (C) in 32 .. 126));
   end loop;
   Put_Line ("PASS generation, length and printable ASCII boundaries");
   pragma Assert (Encode (16#0807060504030201#, "OS", Raw));
   for I in 0 .. 7 loop
      pragma Assert (Raw (32 + I) = U8 (I + 1));
   end loop;
   pragma Assert
     (Matches (Raw, 0, "stone:qemu-virt:dev:motd:v1") and then Raw (27 .. 31) = (27 .. 31 => 0));
   pragma Assert (Raw (40 .. 43) = (2, 0, 79, 83) and then Raw (44 .. 511) = (44 .. 511 => 0));
   Put_Line ("PASS canonical little-endian layout");
   Seal (Raw);
   for I in Raw'Range loop
      Changed     := Raw;
      Changed (I) := Changed (I) xor 1;
      pragma Assert (not Raw_Valid (Changed, Release_Key));
   end loop;
   Put_Line ("PASS mutations at every package byte");
   for I in 0 .. 31 loop
      Changed     := Raw;
      Changed (I) := Changed (I) xor 1;
      Seal (Changed);
      pragma Assert (not Raw_Valid (Changed, Release_Key));
   end loop;
   Put_Line ("PASS signed alternate targets and schemas rejected");
   for L of Bytes'(0, 3, 161, 255) loop
      Changed := Raw;
      Put_Number (Changed, 40, 2, U64 (L));
      Seal (Changed);
      pragma Assert (not Raw_Valid (Changed, Release_Key));
   end loop;
   Changed := Raw;
   Put_Number (Changed, 40, 2, 65535);
   Seal (Changed);
   pragma Assert (not Raw_Valid (Changed, Release_Key));
   Changed := Raw;
   Put_Number (Changed, 32, 8, 0);
   Seal (Changed);
   pragma Assert (not Raw_Valid (Changed, Release_Key));
   for C of Bytes'(0, 31, 127, 255) loop
      Changed      := Raw;
      Changed (42) := C;
      Seal (Changed);
      pragma Assert (not Raw_Valid (Changed, Release_Key));
   end loop;
   for I in 44 .. 447 loop
      Changed     := Raw;
      Changed (I) := 1;
      Seal (Changed);
      pragma Assert (not Raw_Valid (Changed, Release_Key));
   end loop;
   Put_Line ("PASS signed noncanonical contents rejected");
   Changed              := Raw;
   Changed (448 .. 511) := (others => 0);
   pragma Assert (not Raw_Valid (Changed, Release_Key) and then not Raw_Valid (Raw, Test_Key));
   Put_Line ("PASS unsigned and untrusted packages rejected");
   M := Approve (Raw, Test_Seed);
   pragma Assert (Offer_OK (M, Release_Key, Test_Key));
   for I in M'Range loop
      Altered     := M;
      Altered (I) := Altered (I) xor 1;
      pragma Assert (not Offer_OK (Altered, Release_Key, Test_Key));
   end loop;
   Put_Line ("PASS mutations at every manifest byte");
   pragma Assert (not Offer_OK (Approve (Raw, Seed), Release_Key, Release_Key));
   Put_Line ("PASS independent signers required");
   pragma Assert (Join (Raw, M, Release_Key, Test_Key, Bundle));
   pragma Assert (Installed (Bundle, Release_Key, Test_Key));
   pragma Assert (not Installed (Raw, Release_Key, Test_Key));
   for I in Bundle'Range loop
      Changed     := Bundle;
      Changed (I) := Changed (I) xor 1;
      pragma Assert (not Installed (Changed, Release_Key, Test_Key));
   end loop;
   pragma Assert (Encode (9, "different", Raw));
   Seal (Raw);
   pragma Assert (not Join (Raw, M, Release_Key, Test_Key, Bundle));
   Put_Line ("PASS boot binds both approvals to exact package");
   declare
      Previous, Candidate, Torn : Sector;
   begin
      pragma Assert (Encode (1, "Previous release", Raw));
      Seal (Raw);
      pragma Assert (Join (Raw, Approve (Raw, Test_Seed), Release_Key, Test_Key, Previous));
      pragma Assert (Encode (2, (1 .. 160 => 'N'), Raw));
      Seal (Raw);
      pragma Assert (Join (Raw, Approve (Raw, Test_Seed), Release_Key, Test_Key, Candidate));
      for Mask in U8 loop
         Torn := Previous;
         for Chunk in 0 .. 7 loop
            if (Mask and (2 ** Chunk)) /= 0 then
               Torn (64 * Chunk .. 64 * Chunk + 63) := Candidate (64 * Chunk .. 64 * Chunk + 63);
            end if;
         end loop;
         pragma Assert (Installed (Torn, Release_Key, Test_Key) = (Torn = Previous or Torn = Candidate));
      end loop;
   end;
   Put_Line ("PASS all 256 combinations of old and new 64-byte chunks in one update sector");
end Format_Tests;
