with Boot_Trees;    use Boot_Trees;
with Firmware_Result;
with Native_Boards; use Native_Boards;
with Interfaces;    use Interfaces;
function Native_Profile (Tree : System.Address) return Unsigned_32 is
   function Classify (Data : Blob) return Unsigned_32 is (Board_Kind'Pos (Identify (Data)));
   function Result is new Firmware_Result (Classify);
begin
   return Result (Tree);
end Native_Profile;
