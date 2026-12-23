// Chronos-Setup.exe : enveloppe de l'assistant d'installation.
//
// Le programme ne fait rien d'autre que livrer le paquet et ouvrir
// l'assistant : toute la logique reste dans les scripts PowerShell du
// depot, lisibles et relus. Le paquet (une archive git du depot, sans
// aucune valeur de site) est embarque comme ressource, extrait dans un
// dossier protege, puis outils\assistant-chronos.ps1 est lance sans
// console. Le manifeste demande l'elevation : Windows affiche sa demande
// d'autorisation avant meme le demarrage.
//
// Le dossier protege : les scripts y tournent avec l'elevation. Extraits
// dans le dossier temporaire de l'utilisateur, un programme SANS elevation
// de la meme session pouvait les remplacer avant leur lancement, et se faire
// executer avec l'elevation. Ils sont donc extraits
// sous %ProgramData%, ou un simple utilisateur ne peut ni supprimer ni
// renommer ce qu'il n'a pas cree, dans un dossier au nom tire au hasard,
// cree d'emblee avec des droits reserves au systeme et aux administrateurs.
// Il est supprime quand l'assistant se ferme.
//
// Compile par outils\construire-exe.ps1, avec le compilateur C# 5 livre avec
// le .NET Framework 4.8 : rien a installer, ni pour construire, ni pour
// executer.
//
//   Chronos-Setup.exe                     assistant
//   Chronos-Setup.exe --desinstaller      assistant, sur la desinstallation
//   Chronos-Setup.exe --extraire <dossier>  extrait le paquet et s'arrete

using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Windows.Forms;

[assembly: AssemblyTitle("Chronos - installation")]
[assembly: AssemblyDescription("Assistant d'installation du serveur Chronos, occupation des salles")]
[assembly: AssemblyProduct("Chronos")]

static class Programme
{
    [STAThread]
    static int Main(string[] args)
    {
        try
        {
            Assembly moi = Assembly.GetExecutingAssembly();

            if (args.Length == 2 && args[0] == "--extraire")
            {
                Extraire(moi, args[1]);
                return 0;
            }

            string dossier = DossierProtege();
            try
            {
                Extraire(moi, dossier);

                string script = Path.Combine(dossier, @"programme\outils\assistant-chronos.ps1");
                string powershell = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
                string arguments = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File \"" + script + "\"";
                if (args.Length > 0 && args[0] == "--desinstaller") arguments += " -Desinstaller";

                ProcessStartInfo demarrage = new ProcessStartInfo(powershell, arguments);
                demarrage.UseShellExecute = false;
                demarrage.CreateNoWindow = true;
                demarrage.WorkingDirectory = Path.Combine(dossier, "programme");
                using (Process assistant = Process.Start(demarrage))
                {
                    assistant.WaitForExit();
                    return assistant.ExitCode;
                }
            }
            finally
            {
                // Rien ne doit rester : la copie du site en service est sous
                // C:\Chronos, installee par l'assistant.
                try { Directory.Delete(dossier, true); } catch (Exception) { }
            }
        }
        catch (Exception e)
        {
            MessageBox.Show("L'assistant d'installation n'a pas pu demarrer :\r\n\r\n" + e.Message,
                            "Chronos", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    static string DossierProtege()
    {
        string dossier = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
                                      "Chronos-Setup-" + Guid.NewGuid().ToString("N"));
        DirectorySecurity droits = new DirectorySecurity();
        droits.SetAccessRuleProtection(true, false);
        foreach (WellKnownSidType sid in new[] { WellKnownSidType.LocalSystemSid, WellKnownSidType.BuiltinAdministratorsSid })
        {
            droits.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(sid, null), FileSystemRights.FullControl,
                InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow));
        }
        // Le nom est neuf : s'il existait deja, quelqu'un l'aurait prepare.
        if (Directory.Exists(dossier)) throw new IOException("dossier d'extraction deja present : " + dossier);
        Directory.CreateDirectory(dossier, droits);
        return dossier;
    }

    static void Extraire(Assembly moi, string dossier)
    {
        Directory.CreateDirectory(dossier);
        using (Stream flux = moi.GetManifestResourceStream("paquet.zip"))
        {
            if (flux == null) throw new InvalidOperationException("paquet absent de l'executable");
            using (ZipArchive archive = new ZipArchive(flux, ZipArchiveMode.Read))
            {
                archive.ExtractToDirectory(dossier);
            }
        }
    }
}
