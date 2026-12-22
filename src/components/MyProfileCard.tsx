import { useEffect, useRef, useState } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { Camera, Dices, Linkedin, Loader2, Save, Trash2, User } from 'lucide-react';
import { toast } from 'sonner';
import { useAuth } from '@/contexts/AuthContext';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Textarea } from '@/components/ui/textarea';
import {
  MAX_QUOTE_LENGTH,
  deletePhoto,
  drawRandomQuote,
  normalizeLinkedInUrl,
  photoPublicUrl,
  saveMyProfile,
  uploadMyPhoto,
  validatePhotoFile,
} from '@/lib/studentProfiles';

function errorText(error: unknown, fallback: string) {
  if (error && typeof error === 'object' && 'message' in error && typeof error.message === 'string' && error.message) {
    return error.message;
  }
  return fallback;
}

/** Lets a registered student change their photo, LinkedIn link and quote. */
export default function MyProfileCard() {
  const { user, studentInfo, refreshProfile } = useAuth();
  const queryClient = useQueryClient();
  const fileInput = useRef<HTMLInputElement>(null);

  const [quote, setQuote] = useState('');
  const [linkedin, setLinkedin] = useState('');
  const [photoPath, setPhotoPath] = useState<string | null>(null);
  const [linkedinError, setLinkedinError] = useState<string | null>(null);
  const [busy, setBusy] = useState<'photo' | 'quote' | 'save' | null>(null);

  useEffect(() => {
    setQuote(studentInfo?.quote ?? '');
    setLinkedin(studentInfo?.linkedin_url ?? '');
    setPhotoPath(studentInfo?.photo_path ?? null);
  }, [studentInfo?.quote, studentInfo?.linkedin_url, studentInfo?.photo_path]);

  if (!user || !studentInfo) return null;

  const savedPhoto = studentInfo.photo_path ?? null;
  const dirty =
    quote.trim() !== (studentInfo.quote ?? '') ||
    linkedin.trim() !== (studentInfo.linkedin_url ?? '') ||
    photoPath !== savedPhoto;

  const afterSave = async () => {
    await refreshProfile();
    await queryClient.invalidateQueries({ queryKey: ['batch-profiles'] });
  };

  const save = async (next: { quote?: string; linkedin?: string; photoPath?: string | null } = {}) => {
    const linkedinInput = next.linkedin ?? linkedin;
    const normalized = normalizeLinkedInUrl(linkedinInput);
    if (normalized === null) {
      setLinkedinError('Paste your LinkedIn profile link, like https://www.linkedin.com/in/your-name');
      return false;
    }
    setLinkedinError(null);
    const result = await saveMyProfile({
      quote: next.quote ?? quote,
      linkedinUrl: normalized,
      photoPath: next.photoPath !== undefined ? next.photoPath : photoPath,
    });
    setLinkedin(result.linkedin_url ?? '');
    setQuote(result.quote ?? '');
    await afterSave();
    return true;
  };

  const onPickPhoto = async (event: React.ChangeEvent<HTMLInputElement>) => {
    const file = event.target.files?.[0];
    event.target.value = '';
    if (!file) return;
    const problem = validatePhotoFile(file);
    if (problem) {
      toast.error(problem);
      return;
    }
    setBusy('photo');
    try {
      const path = await uploadMyPhoto(user.id, file);
      const previous = savedPhoto;
      if (await save({ photoPath: path })) {
        setPhotoPath(path);
        if (previous && previous !== path) await deletePhoto(previous);
        toast.success('Photo updated. Your batch mates will see it on your card.');
      } else {
        await deletePhoto(path);
      }
    } catch (error) {
      toast.error(errorText(error, 'Could not upload the photo. Please try again.'));
    } finally {
      setBusy(null);
    }
  };

  const onRemovePhoto = async () => {
    if (!savedPhoto) return;
    setBusy('photo');
    try {
      if (await save({ photoPath: null })) {
        setPhotoPath(null);
        await deletePhoto(savedPhoto);
        toast.success('Photo removed.');
      }
    } catch (error) {
      toast.error(errorText(error, 'Could not remove the photo. Please try again.'));
    } finally {
      setBusy(null);
    }
  };

  const onRandomQuote = async () => {
    setBusy('quote');
    try {
      let next = await drawRandomQuote();
      if (next === quote) next = await drawRandomQuote();
      setQuote(next);
    } catch (error) {
      toast.error(errorText(error, 'Could not get a new quote. Please try again.'));
    } finally {
      setBusy(null);
    }
  };

  const onSave = async (event: React.FormEvent) => {
    event.preventDefault();
    setBusy('save');
    try {
      if (await save()) toast.success('Profile saved.');
    } catch (error) {
      toast.error(errorText(error, 'Could not save your profile. Please try again.'));
    } finally {
      setBusy(null);
    }
  };

  const previewUrl = photoPublicUrl(photoPath);

  return (
    <Card className="border-secondary/20">
      <CardHeader>
        <CardTitle className="flex items-center gap-2">
          <User className="w-5 h-5 text-primary" />
          My Profile
        </CardTitle>
        <CardDescription>This is how your card appears to your batch mates.</CardDescription>
      </CardHeader>
      <CardContent>
        <form onSubmit={onSave} className="grid gap-6 md:grid-cols-[180px_1fr]">
          <div className="flex flex-col items-center gap-3">
            <div className="relative h-40 w-40 overflow-hidden rounded-xl border-2 border-secondary/30 bg-gradient-to-br from-primary/10 to-primary/20">
              {previewUrl ? (
                <img src={previewUrl} alt="Your profile photo" className="h-full w-full object-cover" />
              ) : (
                <div className="flex h-full w-full items-center justify-center">
                  <User className="h-16 w-16 text-primary/50" />
                </div>
              )}
              {busy === 'photo' && (
                <div className="absolute inset-0 flex items-center justify-center bg-black/40">
                  <Loader2 className="h-8 w-8 animate-spin text-white" />
                </div>
              )}
            </div>
            <input
              ref={fileInput}
              type="file"
              accept="image/jpeg,image/png,image/webp"
              className="hidden"
              onChange={onPickPhoto}
              data-testid="photo-input"
            />
            <Button type="button" variant="outline" size="sm" disabled={busy !== null} onClick={() => fileInput.current?.click()}>
              <Camera className="mr-2 h-4 w-4" />
              {savedPhoto ? 'Change photo' : 'Upload photo'}
            </Button>
            {savedPhoto && (
              <Button type="button" variant="ghost" size="sm" disabled={busy !== null} onClick={onRemovePhoto}>
                <Trash2 className="mr-2 h-4 w-4" />
                Remove photo
              </Button>
            )}
            <p className="text-center text-xs text-muted-foreground">JPG, PNG or WebP. Large photos are resized.</p>
          </div>

          <div className="space-y-5">
            <div className="grid gap-1 text-sm">
              <span className="font-medium text-foreground">{studentInfo.student_name}</span>
              <span className="text-muted-foreground">{studentInfo.registration_number}</span>
            </div>

            <div className="space-y-2">
              <Label htmlFor="profile-linkedin">LinkedIn profile</Label>
              <div className="relative">
                <Linkedin className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-[#0A66C2]" />
                <Input
                  id="profile-linkedin"
                  inputMode="url"
                  placeholder="https://www.linkedin.com/in/your-name"
                  value={linkedin}
                  onChange={(e) => {
                    setLinkedin(e.target.value);
                    setLinkedinError(null);
                  }}
                  className="pl-9"
                  aria-invalid={linkedinError ? true : undefined}
                  aria-describedby={linkedinError ? 'profile-linkedin-error' : undefined}
                />
              </div>
              {linkedinError && (
                <p id="profile-linkedin-error" className="text-sm text-destructive">
                  {linkedinError}
                </p>
              )}
            </div>

            <div className="space-y-2">
              <div className="flex items-center justify-between gap-2">
                <Label htmlFor="profile-quote">Your quote</Label>
                <Button type="button" variant="ghost" size="sm" disabled={busy !== null} onClick={onRandomQuote}>
                  {busy === 'quote' ? <Loader2 className="mr-2 h-4 w-4 animate-spin" /> : <Dices className="mr-2 h-4 w-4" />}
                  Random quote
                </Button>
              </div>
              <Textarea
                id="profile-quote"
                rows={3}
                maxLength={MAX_QUOTE_LENGTH}
                value={quote}
                onChange={(e) => setQuote(e.target.value)}
                placeholder="Write something about yourself, or pick a random quote"
              />
              <p className="text-right text-xs text-muted-foreground">
                {quote.length}/{MAX_QUOTE_LENGTH}
              </p>
            </div>

            <Button type="submit" disabled={busy !== null || !dirty}>
              {busy === 'save' ? <Loader2 className="mr-2 h-4 w-4 animate-spin" /> : <Save className="mr-2 h-4 w-4" />}
              Save profile
            </Button>
          </div>
        </form>
      </CardContent>
    </Card>
  );
}
