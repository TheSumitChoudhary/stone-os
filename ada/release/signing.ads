with Stone_Types; use Stone_Types;
package Signing is
   procedure Random_Seed (Seed : out Key);
   function Public_Key (Seed : Key) return Key;
   function Sign (Seed : Key; Message : Bytes) return Signature;
end Signing;
