import { IsIn, IsInt, IsOptional, IsString, IsUUID, Matches, MaxLength, Min } from 'class-validator';

export class PrizeClaimDto {
  @IsIn(['GOPAY', 'OVO', 'DANA']) provider!: 'GOPAY' | 'OVO' | 'DANA';
  @IsString() @MaxLength(20) accountNumber!: string;
  @IsString() @MaxLength(100) accountHolderName!: string;
  @IsUUID('4') requestKey!: string;
  @IsInt() @Min(1) @IsOptional() version?: number;
}

export class NotificationReadDto {
  @IsString({ each: true }) @IsOptional() ids?: string[];
}

export class LifecycleEventDto {
  @IsIn(['registration_method_selected', 'results_viewed', 'discussion_opened', 'prize_claim_started']) event!: string;
  @IsUUID('4') eventId!: string;
  @IsUUID('4') sessionId!: string;
  @IsIn(['FREE', 'COIN', 'PREMIUM', 'PAID']) @IsOptional() method?: string;
  @Matches(/^[a-z_]*$/) @IsOptional() link?: string;
}
