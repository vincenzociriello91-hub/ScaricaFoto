// Prove del motore con telefono e chiavetta finti. Uso:  dotnet run --project tests
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

namespace ScaricaFoto.Test
{
    class Fake : IElemento
    {
        public string Nome { get; set; }
        public bool ECartella { get; set; }
        public long Byte { get; set; }
        public string Contenuto = "abc";
        public List<IElemento> Sotto = new List<IElemento>();
        public IEnumerable<IElemento> Figli() { return Sotto; }
        public static string Modo = "ok";   // ok | diversa | nulla
        public void CopiaIn(string cartella)
        {
            if (Modo == "ok") File.WriteAllText(Path.Combine(cartella, Nome), Contenuto);
            else if (Modo == "diversa") File.WriteAllText(Path.Combine(cartella, Nome), Contenuto + "12");
        }
        public static Fake F(string n, long b, string c = "abc") { return new Fake { Nome = n, Byte = b, Contenuto = c }; }
        public static Fake D(string n, params IElemento[] f) { return new Fake { Nome = n, ECartella = true, Sotto = f.ToList() }; }
    }

    static class Programma
    {
        static int prove;
        static void Assert(bool c, string m) { prove++; if (!c) throw new Exception("FALLITO: " + m); }

        static Fake Radice()
        {
            return Fake.D("r",
                Fake.D("DCIM", Fake.F("a.JPG", 3), Fake.F(".trashed.jpg", 3), Fake.F("x.txt", 1), Fake.D("Camera", Fake.F("v.mp4", 3, "xyz"))),
                Fake.D("Android", Fake.D("data", Fake.F("no.jpg", 1)), Fake.D("obb", Fake.F("no2.jpg", 1)), Fake.D("media", Fake.F("si.png", 3))),
                Fake.D("backup.zip", Fake.F("dentro.jpg", 1)),
                Fake.D("$RECYCLE.BIN", Fake.F("cestino.jpg", 1)),
                Fake.D("System Volume Information", Fake.F("sys.jpg", 1)),
                Fake.D("Video.mp4", Fake.F("figlio.mp4", 3)),
                Fake.F("senzaext", 3));
        }

        static Lavoro Nuovo(string tmp, out Rapporto r)
        {
            r = new Rapporto(Path.Combine(tmp, "rapporti" + Guid.NewGuid().ToString("N").Substring(0, 6)));
            return new Lavoro(r, d => 32L << 30) { PassoMs = 5, LimiteBaseS = 1, FermoDiversaMs = 100, FermoIgnotaMs = 50 };
        }

        static int Main()
        {
            var tmp = Path.Combine(Path.GetTempPath(), "sf_cs_" + Guid.NewGuid().ToString("N").Substring(0, 8));
            Directory.CreateDirectory(tmp);
            try
            {
                Rapporto r; var lav = Nuovo(tmp, out r);
                var dest = Path.Combine(tmp, "dest");

                // scansione ed esclusioni
                var p = lav.Prepara(Radice().Sotto, dest, "exFAT");
                var nomi = lav.Trovati.Select(f => f.Cartella + "|" + f.Nome).OrderBy(x => x).ToList();
                Assert(nomi.Contains("DCIM|a.JPG") && nomi.Contains("DCIM\\Camera|v.mp4") && nomi.Contains("Android\\media|si.png"), "trovati: " + string.Join(",", nomi));
                Assert(nomi.Contains("Video.mp4|figlio.mp4"), "cartella chiamata Video.mp4 esplorata");
                Assert(lav.Trovati.Count == 4, "conteggio " + lav.Trovati.Count + ": " + string.Join(",", nomi));
                Assert(p.DaCopiare.Count == 4 && p.GiaPresenti == 0, "piano");

                // nomi e ripresa
                Assert(Util.NomeSicuro("a:b?.") == "a_b_" && Util.NomeSicuro("   ") == "_", "nome sicuro");
                var d = Path.Combine(tmp, "d"); Directory.CreateDirectory(d);
                File.WriteAllText(Path.Combine(d, "a.JPG"), "abc");
                Assert(Util.PercorsoLibero(d, "a.JPG", 3) == null, "ripresa: gia presente");
                Assert(Util.PercorsoLibero(d, "a.JPG", 9).EndsWith("a (1).JPG"), "omonimo diverso");
                File.WriteAllText(Path.Combine(d, "a (1).JPG"), "123456789");
                Assert(Util.PercorsoLibero(d, "a.JPG", 9) == null, "ripresa: copia (1) gia presente");
                Assert(Util.PercorsoLibero(d, "a.JPG", 7).EndsWith("a (2).JPG"), "terzo omonimo");
                Assert(Util.PercorsoLibero(d, "a.JPG", 0).EndsWith("a (2).JPG"), "dimensione ignota: mai sovrascrivere");

                // copia singola
                var a = lav.Trovati.First(f => f.Nome == "a.JPG");
                Fake.Modo = "ok";
                Assert(lav.CopiaUno(a, Path.Combine(d, "nuovo.JPG"), Path.Combine(d, "t1")) == null, "copia ok senza avviso");
                Assert(new FileInfo(Path.Combine(d, "nuovo.JPG")).Length == 3 && !Directory.Exists(Path.Combine(d, "t1")), "copia e temp");
                Fake.Modo = "diversa";
                var av = lav.CopiaUno(a, Path.Combine(d, "div.JPG"), Path.Combine(d, "t2"));
                Assert(av != null && av.Contains("diversa da quella dichiarata") && File.Exists(Path.Combine(d, "div.JPG")), "dimensione diversa: " + av);
                Fake.Modo = "ok";
                av = lav.CopiaUno(new FileTrovato { Item = a.Item, Nome = "a.JPG", Cartella = "", Byte = 0 }, Path.Combine(d, "ign.JPG"), Path.Combine(d, "t3"));
                Assert(av != null && av.Contains("non dichiarata"), "dimensione ignota: " + av);
                Fake.Modo = "nulla";
                string errT = null;
                try { lav.CopiaUno(a, Path.Combine(d, "mai.JPG"), Path.Combine(d, "t4")); } catch (Exception e) { errT = e.Message; }
                Assert(errT != null && errT.Contains("ferma da troppo tempo") && !File.Exists(Path.Combine(d, "mai.JPG")), "timeout");
                Fake.Modo = "ok";

                // FAT32
                var grandi = Fake.D("g", Fake.F("grande.mp4", 5L << 30), Fake.F("ok.mp4", 10));
                var l2 = Nuovo(tmp, out r);
                var pf = l2.Prepara(grandi.Sotto, Path.Combine(tmp, "f32"), "FAT32");
                Assert(pf.TroppoGrandi == 1 && pf.DaCopiare.Count == 1, "FAT32 salta >=4GB");
                var px = l2.Prepara(grandi.Sotto, Path.Combine(tmp, "xf"), "exFAT");
                Assert(px.TroppoGrandi == 0 && px.DaCopiare.Count == 2, "exFAT copia i grandi");

                // percorso completo + rapporto
                var l3 = Nuovo(tmp, out r);
                var base3 = Path.Combine(tmp, "chiav", "FotoCopiate", "Tel");
                r.ImpostaCopia(Path.Combine(tmp, "chiav", "FotoCopiate", "_Rapporti"));
                var p3 = l3.Prepara(Radice().Sotto, base3, "exFAT");
                var es = l3.Copia(p3, Path.Combine(tmp, "chiav", "FotoCopiate"), "X:");
                r.Fine(es.Testo, null);
                Assert(es.Testo == "COMPLETATO" && es.Copiati == 4 && es.Errori == 0, "esito " + es.Testo);
                Assert(File.Exists(Path.Combine(base3, "DCIM", "a.JPG")) && File.Exists(Path.Combine(base3, "DCIM", "Camera", "v.mp4")), "file copiati");
                Assert(!Directory.GetDirectories(Path.Combine(tmp, "chiav", "FotoCopiate"), "_temp_*").Any(), "temp rimossa");
                var t = File.ReadAllText(r.Copia);
                foreach (var v in new[] { "Scansione finita", "Per estensione", "Inizio copia", "OK  DCIM\\a.JPG", "RIEPILOGO: elaborati 4 di 4, copiati 4", "ESITO: COMPLETATO", "Chiusura programma", "FINE RAPPORTO" })
                    Assert(t.Contains(v), "rapporto contiene '" + v + "'");
                // seconda esecuzione: niente duplicati
                var l4 = Nuovo(tmp, out r);
                var p4 = l4.Prepara(Radice().Sotto, base3, "exFAT");
                Assert(p4.DaCopiare.Count == 0 && p4.GiaPresenti == 4, "seconda esecuzione: tutto gia presente");
                Assert(Directory.GetFiles(base3, "*", SearchOption.AllDirectories).Length == 4, "nessun duplicato");

                // tre errori di fila -> si ferma
                Fake.Modo = "nulla";
                var l5 = Nuovo(tmp, out r);
                var base5 = Path.Combine(tmp, "e5");
                var p5 = l5.Prepara(Radice().Sotto, base5, "exFAT");
                var es5 = l5.Copia(p5, base5, "X:");
                Assert(es5.Testo.StartsWith("FERMATO") && es5.Errori == 3, "3 errori di fila: " + es5.Testo + " " + es5.Errori);
                Assert(File.ReadAllText(r.Percorso).Contains("ERRORE  ") && !Directory.GetDirectories(base5, "_temp_*").Any(), "errori nel rapporto");
                Fake.Modo = "ok";

                // annulla dall'utente
                var l6 = Nuovo(tmp, out r);
                var base6 = Path.Combine(tmp, "e6");
                var p6 = l6.Prepara(Radice().Sotto, base6, "exFAT");
                l6.Annulla = true;
                var es6 = l6.Copia(p6, base6, "X:");
                Assert(es6.Annullato && es6.Copiati == 0, "annullato");

                // chiusura forzata: riga scritta, una volta sola; rapporti incompleti segnalati
                var l7 = Nuovo(tmp, out r);
                r.Stato = "copia del file 7 di 20";
                r.ChiusuraForzata("finestra chiusa con la X");
                r.ChiusuraForzata("processo terminato");
                var t7 = File.ReadAllText(r.Percorso);
                Assert(t7.Contains("CHIUSURA FORZATA: finestra chiusa con la X") && t7.Contains("copia del file 7 di 20") && t7.Contains("FINE RAPPORTO"), "chiusura forzata");
                Assert(t7.Split(new[] { "FINE RAPPORTO" }, StringSplitOptions.None).Length == 2, "chiusura una volta sola");
                var cartRap = Path.GetDirectoryName(r.Percorso);
                File.WriteAllText(Path.Combine(cartRap, "ScaricaFoto_20000101_000000.txt"), "10:00:00  avvio senza chiusura\r\n");
                var r2 = new Rapporto(cartRap);
                Assert(r2.Incompleti().Contains("ScaricaFoto_20000101_000000.txt") && !r2.Incompleti().Contains(Path.GetFileName(r.Percorso)), "rapporto senza chiusura segnalato");
            }
            catch (Exception e) { Console.WriteLine(e); return 1; }
            finally { try { Directory.Delete(tmp, true); } catch { } }
            Console.WriteLine("TUTTE LE PROVE OK (" + prove + " controlli)");
            return 0;
        }
    }
}
