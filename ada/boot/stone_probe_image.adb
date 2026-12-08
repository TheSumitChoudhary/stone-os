with Ada.Command_Line; use Ada.Command_Line;
with Ada.Streams;      use Ada.Streams;
with Ada.Streams.Stream_IO;
with Ada.Text_IO;
with GNAT.OS_Lib;
with Stone_Types;      use Stone_Types;
procedure Stone_Probe_Image is
   package IO renames Ada.Streams.Stream_IO;
   package OS renames GNAT.OS_Lib;
   use type OS.File_Descriptor;
   use type IO.Count;
   use type U64;
   Page        : constant := 4096;
   Kernel_Size : constant := 16#780000#;
   type Bytes_Access is access Bytes;
   Bad_Image : exception;

   procedure Read_Exactly (File : IO.File_Type; Data : out Bytes) is
      Buffer : Stream_Element_Array (1 .. Stream_Element_Offset (Data'Length)) with
         Import,
         Address => Data'Address;
      Last : Stream_Element_Offset;
   begin
      IO.Read (File, Buffer, Last);
      if Last /= Buffer'Last or else not IO.End_Of_File (File) then
         raise Bad_Image;
      end if;
   end Read_Exactly;

   procedure Save_New (Name : String; Data : Bytes) is
      FD   : OS.File_Descriptor := OS.Create_New_File (Name, OS.Binary);
      Done : Natural            := 0;
      N    : Integer;
      OK   : Boolean;
   begin
      if FD = OS.Invalid_FD then
         raise Bad_Image with "output already exists or is inaccessible";
      end if;
      begin
         while Done < Data'Length loop
            N := OS.Write (FD, Data (Data'First + Done)'Address, Data'Length - Done);
            if N <= 0 then
               raise Bad_Image;
            end if;
            Done := Done + N;
         end loop;
         OS.Close (FD, OK);
         FD := OS.Invalid_FD;
         if not OK then
            raise Bad_Image;
         end if;
      exception
         when others =>
            if FD /= OS.Invalid_FD then
               OS.Close (FD);
            end if;
            OS.Delete_File (Name, OK);
            raise;
      end;
   end Save_New;

   File : IO.File_Type;
begin
   if Argument_Count /= 3 or else (Argument (1) /= "pack" and then Argument (1) /= "check") then
      Ada.Text_IO.Put_Line
        (Ada.Text_IO.Standard_Error,
         "Usage: pack|check REFERENCE-IMAGE ANDROID-BOOT-IMAGE");
      Set_Exit_Status (Failure);
      return;
   end if;
   IO.Open (File, IO.In_File, Argument (2));
   if IO.Size (File) not in 80 .. Kernel_Size then
      raise Bad_Image;
   end if;
   declare
      Size   : constant Natural      := Natural (IO.Size (File));
      Total  : constant Natural      := Page + ((Size + Page - 1) / Page) * Page;
      Buffer : constant Bytes_Access := new Bytes (0 .. Total - 1);
      Expected : Bytes renames Buffer.all;
      Raw : Bytes renames Expected (Page .. Page + Size - 1);
   begin
      Expected (0 .. Page - 1)                := (others => 0);
      Expected (Page + Size .. Expected'Last) := (others => 0);
      Read_Exactly (File, Raw);
      IO.Close (File);
      if not Matches (Raw, Page + 56, "ARM" & Character'Val (16#64#))
        or else Number (Raw, Page + 8, 8) /= 16#80000#
        or else Number (Raw, Page + 24, 8) /= 8
      then
         raise Bad_Image;
      end if;
      if Matches (Raw, Page + 64, "STONEABI") then
         if Size > 1024 * 1024
           or else Number (Raw, Page + 16, 8) not in U64 (Size) .. 2 * 1024 * 1024
           or else Number (Raw, Page + 72, 8) /= 16#FFFF_FFFF#
         then
            raise Bad_Image;
         end if;
      elsif not Matches (Raw, Page + 64, "STONEKRN")
        or else Size /= Kernel_Size
        or else Number (Raw, Page + 16, 8) /= Kernel_Size
      then
         raise Bad_Image;
      end if;
      Put_Text (Expected, 0, "ANDROID!");
      Put_Number (Expected, 8, 4, U64 (Size));
      Put_Number (Expected, 20, 4, 1584);
      Put_Number (Expected, 40, 4, 4);
      if Argument (1) = "pack" then
         Save_New (Argument (3), Expected);
      else
         IO.Open (File, IO.In_File, Argument (3));
         if IO.Size (File) /= IO.Count (Total) then
            raise Bad_Image;
         end if;
         declare
            Actual : constant Bytes_Access := new Bytes (Expected'Range);
         begin
            Read_Exactly (File, Actual.all);
            IO.Close (File);
            if Actual.all /= Expected then
               raise Bad_Image;
            end if;
         end;
      end if;
   end;
exception
   when Bad_Image | IO.Name_Error | IO.Use_Error | IO.End_Error | IO.Device_Error =>
      Ada.Text_IO.Put_Line
        (Ada.Text_IO.Standard_Error,
         "Invalid reference Image, mismatched image, or file I/O error.");
      Set_Exit_Status (Failure);
end Stone_Probe_Image;
