// Parte che parla con Windows: telefoni (Shell.Application, COM), chiavette e dischi.
// Tutto il COM della Shell deve girare sullo stesso thread STA: vedi ThreadSta.
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Threading;

namespace ScaricaFoto
{
    public class ThreadSta
    {
        readonly BlockingCollection<Action> coda = new BlockingCollection<Action>();
        public ThreadSta()
        {
            var t = new Thread(() => { foreach (var a in coda.GetConsumingEnumerable()) { try { a(); } catch { } } });
            t.SetApartmentState(ApartmentState.STA);
            t.IsBackground = true;
            t.Start();
        }
        public void Esegui(Action a) { coda.Add(a); }
    }

    // Un file o una cartella vista dalla Shell di Windows (telefono MTP/PTP, chiavetta, ...).
    public class ShellElemento : IElemento
    {
        readonly dynamic shell;
        readonly dynamic item;
        public ShellElemento(dynamic shell, dynamic item) { this.shell = shell; this.item = item; }

        public bool ECartella { get { return (bool)item.IsFolder; } }
        public string Nome
        {
            get
            {
                string n = null;
                try { n = (string)item.ExtendedProperty("System.FileName"); } catch { }
                if (string.IsNullOrEmpty(n)) n = (string)item.Name;
                // Explorer puo' nascondere l'estensione in Name: se manca, prova con l'ultimo pezzo del percorso.
                if (n.IndexOf('.') < 0 && !ECartella)
                {
                    try { var p = (string)item.Path; var l = p.Substring(p.LastIndexOfAny(new[] { '\\', '/' }) + 1); if (l.Contains(".")) n = l; } catch { }
                }
                return n;
            }
        }
        public long Byte
        {
            get
            {
                try { object d = item.ExtendedProperty("System.Size"); if (d != null) return Convert.ToInt64(d); } catch { }
                return 0;
            }
        }
        public DateTime? Data
        {
            get
            {
                try { object d = item.ExtendedProperty("System.ItemDate"); if (d is DateTime) return (DateTime)d; DateTime t; if (d != null && DateTime.TryParse(d.ToString(), out t)) return t; } catch { }
                try { return (DateTime)item.ModifyDate; } catch { }
                return null;
            }
        }
        public IEnumerable<IElemento> Figli() { return Elenca(shell, item.GetFolder); }
        public void CopiaIn(string cartella) { shell.NameSpace(cartella).CopyHere(item, 1556); }   // 1556 = senza finestre, senza domande

        public static IEnumerable<IElemento> Elenca(dynamic shell, dynamic cartella)
        {
            dynamic elementi = cartella.Items();
            int n = elementi.Count;
            for (int i = 0; i < n; i++) yield return new ShellElemento(shell, elementi.Item(i));
        }
    }

    public class Sorgente
    {
        public string Testo, Nome, Dispositivo;     // Dispositivo = "E:" per chiavette, null per i telefoni
        public IEnumerable<IElemento> Radice;
    }

    public class Destinazione
    {
        public string Testo, Radice, Dispositivo, FileSystem;
        public long Liberi;
        public bool Chiavetta;
    }

    public static class Dispositivi
    {
        public static dynamic NuovaShell() { return Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application")); }

        public static long SpazioLibero(string dispositivo) { return new DriveInfo(dispositivo).AvailableFreeSpace; }
        static string Sigla(DriveInfo d) { return d.Name.TrimEnd('\\'); }
        static IEnumerable<DriveInfo> Dischi()
        {
            return DriveInfo.GetDrives().Where(d => { try { return d.IsReady && (d.DriveType == DriveType.Removable || d.DriveType == DriveType.Fixed); } catch { return false; } });
        }
        public static string SistemaDisco() { return Path.GetPathRoot(Environment.SystemDirectory).TrimEnd('\\'); }

        // Telefoni collegati + chiavette/schede: da qui si puo' prelevare.
        public static List<Sorgente> Sorgenti(dynamic shell, Rapporto r)
        {
            var res = new List<Sorgente>();
            foreach (var d in Dischi()) r.Scrivi("Disco: " + Sigla(d) + " '" + d.VolumeLabel + "' " + d.DriveType + " " + d.DriveFormat + " totale " + Util.Gb(d.TotalSize) + " GB liberi " + Util.Gb(d.AvailableFreeSpace) + " GB");
            dynamic pc = shell.NameSpace(17);
            dynamic voci = pc.Items();
            int n = voci.Count;
            for (int i = 0; i < n; i++)
            {
                dynamic it = voci.Item(i);
                string path = (string)it.Path, nome = (string)it.Name;
                bool fs = (bool)it.IsFileSystem;
                r.Scrivi("Voce di Questo PC: '" + nome + "' percorso '" + path + "' fileSystem " + fs);
                if ((path.Contains("usb#") || !fs) && !Regex.IsMatch(path, "^[A-Za-z]:"))
                    res.Add(new Sorgente { Testo = "Telefono: " + nome, Nome = nome, Radice = new ShellElemento(shell, it).Figli() });
            }
            // Chiavette, schede e dischi esterni (Windows vede i dischi USB grandi come "fissi"); mai il disco di Windows.
            foreach (var d in Dischi().Where(x => Sigla(x) != SistemaDisco()))
            {
                var tipo = d.DriveType == DriveType.Removable ? "Chiavetta o scheda di memoria" : "Disco";
                var nome = d.VolumeLabel.Length > 0 ? d.VolumeLabel + " (" + Sigla(d) + ")" : tipo + " (" + Sigla(d) + ")";
                res.Add(new Sorgente { Testo = tipo + ": " + nome, Nome = nome, Dispositivo = Sigla(d), Radice = ShellElemento.Elenca(shell, shell.NameSpace(d.Name)) });
            }
            return res;
        }

        // Posti dove salvare (mai la sorgente). Chiavette per prime se si copia dal telefono, il computer per primo se si copia da una chiavetta.
        public static List<Destinazione> Destinazioni(Sorgente s)
        {
            var sistema = SistemaDisco();
            var imm = Environment.GetFolderPath(Environment.SpecialFolder.MyPictures);
            if (string.IsNullOrEmpty(imm)) imm = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Pictures");
            long liberiPc = SpazioLibero(sistema);
            var pc = new Destinazione
            {
                Testo = "Questo computer (cartella Immagini, liberi " + (liberiPc / 1073741824.0).ToString("N1") + " GB)",
                Radice = Path.Combine(imm, "FotoCopiate"), Dispositivo = sistema, FileSystem = new DriveInfo(sistema).DriveFormat, Liberi = liberiPc
            };
            var chiavette = new List<Destinazione>(); var altri = new List<Destinazione>();
            foreach (var d in Dischi())
            {
                var sig = Sigla(d);
                if (sig == sistema || sig == s.Dispositivo) continue;
                bool chiav = d.DriveType == DriveType.Removable;
                var x = new Destinazione
                {
                    Testo = (chiav ? "Chiavetta " : "Altro disco ") + sig + " (" + d.VolumeLabel + ", " + d.DriveFormat + ", liberi " + (d.AvailableFreeSpace / 1073741824.0).ToString("N1") + " GB)",
                    Radice = Path.Combine(d.Name, "FotoCopiate"), Dispositivo = sig, FileSystem = d.DriveFormat, Liberi = d.AvailableFreeSpace, Chiavetta = chiav
                };
                (chiav ? chiavette : altri).Add(x);
            }
            var res = new List<Destinazione>();
            if (s.Dispositivo != null) res.Add(pc);
            res.AddRange(chiavette); res.AddRange(altri);
            if (s.Dispositivo == null) res.Add(pc);
            return res;
        }
    }
}
