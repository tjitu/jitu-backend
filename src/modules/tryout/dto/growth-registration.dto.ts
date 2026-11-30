import { Type } from 'class-transformer';
import { IsEmail, IsIn, IsInt, IsObject, IsOptional, IsString, IsUUID, MaxLength, Min, ValidateNested } from 'class-validator';

export class RegistrationParticipantDto {
  @IsString() @MaxLength(40) phoneNumber!: string;
  @IsEmail() @MaxLength(254) email!: string;
  @IsString() @MaxLength(150) school!: string;
}

export class GrowthSubmissionDto {
  @IsString() @MaxLength(31) @IsOptional() instagramUsername?: string;
  @IsObject() checklist!: Record<string, boolean>;
  @ValidateNested() @Type(() => RegistrationParticipantDto) @IsOptional() participantDetails?: RegistrationParticipantDto;
  @IsUUID('4') requestKey!: string;
  @IsUUID('4') @IsOptional() sessionId?: string;
  @IsInt() @Min(0) configVersion!: number;
  @IsInt() @Min(1) @IsOptional() communityVersion?: number;
  @IsInt() @Min(1) @IsOptional() version?: number;
}
export class UnlockSolutionDto {
  @IsInt() @Min(0) @IsOptional() expectedSolutionPrice?: number;
}
export class RegisterTryoutDto {
  @IsIn(['FREE', 'PREMIUM']) @IsOptional() mode?: 'FREE' | 'PREMIUM';
  @IsInt() @Min(0) @IsOptional() expectedSolutionPrice?: number;
  @ValidateNested() @Type(() => GrowthSubmissionDto) @IsOptional() growth?: GrowthSubmissionDto;
}
export class GrowthClientEventDto {
  @IsIn(['registration_button_clicked','registration_method_selected','results_viewed','discussion_opened','prize_claim_started','social_engagement_modal_viewed','social_engagement_link_clicked',
    'social_engagement_modal_abandoned','community_invitation_clicked','community_invitation_viewed']) event!: string;
  @IsUUID('4') eventId!: string;
  @IsUUID('4') sessionId!: string;
  @IsIn(['follow','likeTag','repost','story','community']) @IsOptional() link?: string;
  @IsIn(['FREE','COIN','PREMIUM','PAID']) @IsOptional() method?: string;
}
